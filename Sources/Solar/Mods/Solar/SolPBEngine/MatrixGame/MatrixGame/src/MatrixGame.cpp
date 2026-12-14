// MatrixGame - SR2 Planetary battles engine
// Copyright (C) 2012, Elemental Games, Katauri Interactive, CHK-Games
// Licensed under GPLv2 or any later version
// Refer to the LICENSE file included

// MatrixGame.cpp : Defines the entry point for the application.
//
#include "stdafx.h"
#include "MatrixMissingAsset.hpp"
#include <set>
#include "MatrixGame.h"
#include "MatrixBattleProfile.hpp"
#include "MatrixRenderProfile.hpp"
#include "MatrixBattleScript.hpp"
#include "MatrixEditorCapture.hpp"
#include "MatrixNavigationTrace.hpp"
#include <algorithm>
#include <array>
#include <cstdio>
#include <memory>
#include <shlobj.h>
#include <string>
#include <vector>
#include <psapi.h>
#include "PBModConfig.hpp"
#include "MatrixMap.hpp"
#include "MatrixFormGame.hpp"
#include "Interface/CInterface.h"
#include "Interface/CConstructor.h"
#include "MatrixRenderPipeline.hpp"
#include "MatrixGameDll.hpp"
#include "ShadowStencil.hpp"
#include "VOLightParameters.hpp"
#include "MatrixLoadProgress.hpp"
#include "MatrixFlyer.hpp"
#include "MatrixMapStatic.hpp"
#include "MatrixObjectCannon.hpp"
#include "MatrixRobot.hpp"
#include "MatrixRobotCollision.hpp"
#include "MatrixMultiSelection.hpp"
#include "MatrixTerSurface.hpp"
#include "MatrixSkinManager.hpp"
#include "MatrixSoundManager.hpp"
#include "Interface/CIFaceMenu.h"
#include "Interface/MatrixHint.hpp"
#include "Interface/CHistory.h"
#include "MatrixInstantDraw.hpp"
#include "MatrixSampleStateManager.hpp"


#include <stdio.h>
#include <time.h>

#include <ddraw.h>

////////////////////////////////////////////////////////////////////////////////
CHeap * g_MatrixHeap;
CBlockPar *g_MatrixData;
static CBlockPar *g_BattleAssets;

CWStr BattleAsset(const CWStr &key, const CWStr &fallback)
{
    if (!g_BattleAssets) return fallback;
    CWStr asset = PBModConfig::Alias(*g_BattleAssets, key);
    return asset.IsEmpty() ? fallback : asset;
}

CWStr BattleRobotModel(const wchar *category, int id, const CWStr &fallback)
{
    CWStr key(L"Robot.", g_MatrixHeap);
    key.Add(category).Add(L".").Add(id).Add(L".Model");
    CWStr model = BattleAsset(key, CWStr(g_MatrixHeap));
    if (model.IsEmpty()) return fallback;
    if (model.GetLen() < 3 || _wcsicmp(model.Get() + model.GetLen() - 3, L".vo"))
        model += L".vo";
    return model;
}
CMatrixMapLogic * g_MatrixMap;
CRenderPipeline   *g_Render;
CLoadProgress     *g_LoadProgress;

static std::vector<DWORD> CheckCatalogModel(const CWStr &owner,const CWStr &model,int socket,bool shaft,FILE *report)
{
    CStorage storage;
    auto fail=[&](const wchar_t *reason) {
        ERROR_S(L"PB catalog asset " + owner + L" (" + model + L"): " + reason);
    };
    CWStr resolved;
    if (!CFile::FileExist(resolved,model.Get())) fail(L"model file is missing");
    if (!storage.Load(resolved.Get())) fail(L"cannot read VO storage");

    auto *frame=storage.GetBuf(L"frames",L"data",ST_BYTE);
    auto *anim=storage.GetBuf(L"anims",L"cnt",ST_DWORD);
    if (!frame || !frame->GetArraysCount() || frame->GetArrayLength(0)<sizeof(SVOKadr) ||
        !anim || !anim->GetArraysCount() || !anim->GetArrayLength(0) || !anim->GetFirst<DWORD>(0)[0])
        fail(L"VO requires a frame and a nonempty first animation");

    auto *ids=storage.GetBuf(L"matrices",L"id",ST_DWORD);
    const auto count=ids && ids->GetArraysCount() ? ids->GetArrayLength(0) : 0;
    auto *names = storage.GetBuf(L"matrices", L"name", ST_WCHAR);
    auto *propertyNames = storage.GetBuf(L"properties", L"name", ST_WCHAR);
    auto *propertyValues = storage.GetBuf(L"properties", L"value", ST_WCHAR);
    if (propertyNames && (!propertyValues || propertyValues->GetArraysCount() != propertyNames->GetArraysCount()))
        fail(L"VO property columns have different lengths");
    if (names && names->GetArraysCount() != count) fail(L"VO attachment columns have different lengths");
    if (names)
        for (DWORD i = 0; i < count; ++i)
        {
            const CWStr name = names->GetAsWStr(i);
            if (name.Get()[0] != L'$') continue;
            CWStr parameters;
            if (propertyNames)
                for (DWORD j = 0; j < propertyNames->GetArraysCount(); ++j)
                    if (propertyNames->GetAsWStr(j) == name)
                    {
                        parameters = propertyValues->GetAsWStr(j);
                        break;
                    }
            if (!VOHasLightParameters(parameters))
                fail((CWStr(L"invalid light parameters for ") + name).Get());
        }
    int fire=0, linked=0;
    std::vector<DWORD> attachmentIds;
    if (count)
    {
        const DWORD *values=ids->GetFirst<DWORD>(0);
        attachmentIds.assign(values,values+count);
        for (DWORD i=0;i<count;++i)
        {
            if (values[i]>=50 && values[i]<=59) ++fire;
            if (values[i]==DWORD(socket)) ++linked;
            for (DWORD j=0;j<i;++j)
                if (values[i]==values[j]) fail(L"duplicate attachment matrix ID");
        }
    }
    if (socket>=0 && linked!=1) fail(L"required attachment matrix is missing");
    if (shaft && (fire<1 || fire>2)) fail(L"turret shaft requires one or two Fire matrices (50-59)");
    fwprintf(report,L"VO %ls: %ls OK\n",owner.Get(),model.Get());
    return attachmentIds;
}

static int CheckReinforcementPresets(const wchar_t *input, const wchar_t *report)
{
    FILE *file = _wfopen(report, L"w, ccs=UTF-8");
    if (!file) return 2;
    int status = 1;
    try
    {
        CBlockPar config(true);
        config.LoadFromTextFile(input);
        auto *orders = config.BlockGetNE(L"FlyerOrders");
        auto *giveBot = orders ? orders->BlockGetNE(L"GiveBot") : nullptr;
        if (giveBot)
        {
            const auto presets = ReadReinforcementPresets(*giveBot);
            for (const auto &preset : presets)
            {
                const auto &bot = preset.bot;
                fwprintf(file, L"%d: chassis=%d hull=%d head=%d HP=%g strength=%g weapons=",
                    preset.score, bot.m_Chassis.m_nKind, bot.m_Armor.m_Unit.m_nKind,
                    bot.m_Head.m_nKind, preset.hitpoints, bot.m_Strength);
                for (const auto &weapon : bot.m_Weapon)
                    if (weapon.m_Unit.m_nKind) fwprintf(file, L" %d", weapon.m_Unit.m_nKind);
                fwprintf(file, L"\n");
            }
            fwprintf(file, L"Presets: %zu\n", presets.size());
            if (!presets.empty()) status = 0;
        }
    }
    catch (CException *error)
    {
        fwprintf(file, L"%ls\n", error->Info().Get());
        delete error;
    }
    fclose(file);
    return status;
}

static int CheckBattleResources(const wchar_t *language, const wchar_t *report)
{
    FILE *file = _wfopen(report, L"w, ccs=UTF-8");
    if (!file) return 2;
    int status = 0;
    try
    {
        CBlockPar config(true);
        const wchar_t *lang = wcscmp(language, L"-") == 0 ? nullptr : language;
        CBlockPar assets(true);
        const CWStr mods=PBModConfig::ReadList();
        PBModConfig::Apply(config,mods,lang,L"data.txt");
        PBModConfig::Apply(assets,mods,lang,L"cache.txt");
        g_Config.ReadExtraResources(config);
        g_Config.ReadTurretCatalog(config);
        g_Config.ReadArsenalParts(config);

        if (g_Config.m_RegeneratorDefined || g_Config.m_ArsenalHullDefined)
        {
            auto checkRobot=[&](const wchar_t *id,const wchar_t *key,const wchar_t *fallback,int socket) {
                CWStr path=PBModConfig::Alias(assets,CWStr(key));
                if (path.IsEmpty()) path=fallback;
                if (path.GetLen()<3 || _wcsicmp(path.Get()+path.GetLen()-3,L".vo")) path+=L".vo";
                CheckCatalogModel(CWStr(id),path,socket,false,file);
            };
            if (g_Config.m_RegeneratorDefined)
                checkRobot(L"sol-pb-arsenal:regenerator",L"Robot.Head.5.Model",L"Matrix\\Robot\\Head5",-1);
            if (g_Config.m_ArsenalHullDefined)
                checkRobot(L"sol-pb-arsenal:arsenal",L"Robot.Armor.7.Model",L"Matrix\\Robot\\Armor7",1);
        }
        for (const auto &entry:g_Config.m_CatalogTurrets)
        {
            const CWStr id(entry.first.c_str());
            const auto &turret=entry.second;
            for (const wchar_t *part:{ L"Turret",L"Shaft" })
            {
                const bool shaft=*part==L'S';
                CWStr path=PBModConfig::Alias(assets,CWStr(L"Cannon.")+turret.modelSuffix+L"."+part);
                if (path.IsEmpty())
                {
                    if (turret.modelSuffix==CWStr(turret.baseKind)) continue; // Stock resource can be inside robots.pkg.
                    path=CWStr(L"Matrix\\Cannon\\")+part+turret.modelSuffix+L".vo";
                }
                CheckCatalogModel(id,path,shaft ? -1 : 20,shaft,file);
            }
        }
        if (auto *assembly=config.BlockGetNE(L"PBFlyerAssembly"))
        {
            for (int i=0;i<assembly->BlockCount();++i)
            {
                auto *hull=assembly->BlockGet(i);
                const CWStr id=CWStr(L"PBFlyerAssembly.")+assembly->BlockGetName(i);
                if (!hull->BlockCount() || hull->BlockGetName(0)!=L"Body" || hull->BlockCount(L"Body")!=1)
                    ERROR_S(L"Flyer requires one Body as its first part: " + id);
                auto *body=hull->BlockGet(0);
                const auto attachments=CheckCatalogModel(id,body->ParGet(L"Model"),-1,false,file);
                for (int j=1;j<hull->BlockCount();++j)
                {
                    const auto &name=hull->BlockGetName(j);
                    auto *part=hull->BlockGet(j);
                    const auto model=part->ParGetNE(L"Model");
                    if (name==L"Fire" || (name==L"Weapon" && model.IsEmpty())) continue;
                    const auto matrix=part->ParGetNE(L"Matrix").Trim();
                    if (!matrix.IsOnlyInt() || matrix.GetInt()<0 ||
                        std::find(attachments.begin(),attachments.end(),DWORD(matrix.GetInt()))==attachments.end())
                        ERROR_S(L"Flyer body is missing attachment " + id + L"." + name + L": " + matrix);
                    CheckCatalogModel(id+L"."+name,model,-1,false,file);
                }
            }
        }
        if (auto *catalog = config.BlockGetNE(L"PBCatalog"))
            for (const auto &pool : PBPartCatalog::pools)
                if (auto *parts = catalog->BlockGetNE(pool.name))
                    for (int i = 0; i < parts->BlockCount(); ++i)
                    {
                        const auto &id = parts->BlockGetName(i);
                        fwprintf(file, L"%ls %ls base=%ls\n", pool.name, id.Get(),
                            parts->BlockGet(i)->ParGet(L"Base").Get());
                    }
        fwprintf(file, L"Resource count: %d\n", g_Config.m_ResourceCount);
        for (int r = MAX_RESOURCES; r < g_Config.m_ResourceCount; ++r)
        {
            const auto &resource = g_Config.ExtraResource(r);
            fwprintf(file, L"%ls %ls: initial=%d, base=%d, half production=%d\n",
                resource.id.Get(), resource.name.Get(), resource.initial, resource.income[0],
                g_Config.ExtraIncome(r, 0, 50));
            for (int i = 1; i < 5; ++i)
                if (resource.income[i])
                    fwprintf(file, L"Factory %d = %d (at 50%%: %d)\n", i, resource.income[i],
                        g_Config.ExtraIncome(r, i, 50));
            for (int i = 0; i < CANNON_TYPE_CNT; ++i)
                if (g_Config.m_CannonsProps[i].m_Resources[r])
                    fwprintf(file, L"Cannon %d = %d\n", i + 1, g_Config.m_CannonsProps[i].m_Resources[r]);
            const int first[] = { HEAD1_TITAN, ARMOR1_TITAN, WEAPON1_TITAN, CHASSIS1_TITAN, PRICE_LAST };
            const wchar_t *labels[] = { L"Head", L"Armor", L"Weapon", L"Chassis" };
            for (int group = 0; group < 4; ++group)
                for (int i = first[group]; i < first[group + 1]; i += MAX_RESOURCES)
                    if (int cost = g_Config.PartPrice(i, r))
                        fwprintf(file, L"%ls %d = %d\n", labels[group], (i - first[group]) / MAX_RESOURCES + 1, cost);
        }
    }
    catch (CException *error)
    {
        fwprintf(file, L"%ls\n", error->Info().Get());
        delete error;
        status = 1;
    }
    fclose(file);
    return status;
}

namespace
{
    struct EditorCapture
    {
        wchar_t path[MAX_PATH]{};
        D3DXVECTOR3 eye, target, up;
        float fov = 0;
        int framesLeft = 1;
        int ticksBeforeCapture = 0;
        bool fixedSeed = false;

        EditorCapture()
        {
            wchar_t values[512]{};
            const DWORD pathLength = GetEnvironmentVariableW(L"PB_COMPARE_IMAGE", path, _countof(path));
            const DWORD valueLength = GetEnvironmentVariableW(L"PB_COMPARE_CAMERA", values, _countof(values));
            if (!pathLength || pathLength >= _countof(path) || !valueLength || valueLength >= _countof(values) ||
                swscanf_s(values, L"%f %f %f %f %f %f %f %f %f %f",
                    &eye.x, &eye.y, &eye.z, &target.x, &target.y, &target.z, &up.x, &up.y, &up.z, &fov) != 10 ||
                !(fov > 0.1f && fov < 3.f))
                path[0] = 0;
            wchar_t frames[16]{};
            const DWORD frameLength = GetEnvironmentVariableW(L"PB_COMPARE_FRAMES", frames, _countof(frames));
            if (path[0] && frameLength && frameLength < _countof(frames))
            {
                wchar_t *end = nullptr;
                const unsigned long count = wcstoul(frames, &end, 10);
                if (*end == 0 && count >= 1 && count <= 240)
                {
                    framesLeft = static_cast<int>(count);
                    fixedSeed = true;
                }
            }
            const DWORD stepLength=GetEnvironmentVariableW(L"PB_COMPARE_SIM_TICKS",frames,_countof(frames));
            if (path[0] && stepLength && stepLength<_countof(frames)) {
                wchar_t *end=nullptr;
                const unsigned long count=wcstoul(frames,&end,10);
                if (*end==0 && count<=3000) {
                    ticksBeforeCapture=static_cast<int>(count);
                    fixedSeed=true;
                }
            }
        }
    };

    EditorCapture &GetEditorCapture()
    {
        static EditorCapture settings;
        return settings;
    }
}

bool EditorCapturePending()
{
    return GetEditorCapture().path[0] != 0;
}

bool ApplyEditorCaptureCamera(D3DXMATRIX &view, D3DXMATRIX &projection)
{
    if (!EditorCapturePending()) return false;
    auto &capture = GetEditorCapture();
    D3DXMatrixLookAtLH(&view, &capture.eye, &capture.target, &capture.up);
    D3DXMatrixPerspectiveFovLH(&projection, capture.fov, 1280.f / 720.f, 1.f, 20000.f);
    return true;
}

void CompleteEditorCapture()
{
    if (!EditorCapturePending()) return;
    auto &capture = GetEditorCapture();
    if (--capture.framesLeft > 0) return;
    IDirect3DSurface9 *image = nullptr;
    if (SUCCEEDED(g_D3DD->GetRenderTarget(0, &image)) && image)
    {
        D3DXSaveSurfaceToFileW(capture.path, D3DXIFF_PNG, image, nullptr, nullptr);
        image->Release();
    }
    capture.path[0] = 0;
    SETFLAG(g_Flags, GFLAG_EXITLOOP);
}

enum class EGroundOrderTest { Individual, Deck, AttackMove, AttackDetour, AttackPortal, AttackTunnel, AttackChamber, Ramp, Formation, FormationMerge, Sheltered, LayeredSheltered, Stress };

enum class EBridgeTrafficTest { Crossing, Approaches, Cancel, Loss, Backout };

static int TestBridgeTraffic(CFormMatrixGame &form,const wchar_t *report,EBridgeTrafficTest mode,
                             bool bent,bool hostileExit,int requiredChassis)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    using Ref=std::unique_ptr<SObjectCore,decltype(releaseCore)>;
    struct Crossing { Ref core; CPoint goal; int direction; bool entered=false; };
    std::vector<Crossing> crossing;
    std::vector<CMatrixRobotAI *> blockers;
    const bool approaches=mode==EBridgeTrafficTest::Approaches;
    int chassisMask=0;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (!obj->IsLiveRobot()) continue;
        auto *robot=obj->AsRobot();
        const float x=robot->m_PosX;
        const int player=g_MatrixMap->PlayerSideId();
        if (obj->GetSide()!=player && !(hostileExit && x==500.f &&
                g_MatrixMap->AreBattleOpponents(player,obj->GetSide()))) continue;
        if (x==320.f || x==500.f) {
            blockers.push_back(robot);
        } else {
            const bool eastbound=x<320.f;
            const int goalX=eastbound ? (bent ? (x>=200.f ? 52 : 55) : (x>=200.f ? 70 : 66)) :
                (x<=(bent ? 490.f : 600.f) ? 13 : 17);
            const int goalY=eastbound ? (bent ? (x>=200.f ? 100 : 96) : 58) : 54;
            const int targetX=approaches ? (eastbound ? (x>=200.f ? 78 : 66) : (x<=600.f ? 7 : 17)) : goalX;
            crossing.push_back({Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore),CPoint(targetX,goalY),eastbound ? 1 : -1});
            chassisMask|=1<<(robot->m_Unit[0].m_Kind-1);
        }
    }
    if (crossing.size()!=4 || blockers.size()!=(approaches ? 0u : 2u) || (requiredChassis && chassisMask!=requiredChassis)) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore { ~Restore() { g_MatrixMap->m_NavigationTestDirectOrders=false; } } restore;
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    const auto send=[](Crossing &order) {
        order.core->m_Object->AsRobot()->MoveTo(order.goal.x,order.goal.y,EBridgeGoalSurface::Automatic);
    };
    for (auto &order : crossing) {
        if (approaches) order.core->m_Object->AsRobot()->SetGroupLogic(-1);
        send(order);
    }
    constexpr int clearTick=400, resumeDelay=180;
    Crossing *interrupted=nullptr;
    int interruptAt=-1,arrived=0,entered=0,peakInside=0,departures[2]={},blockedAfterCancel=0;
    bool premature=false,overlap=false,canceled=false,lost=false;
    const bool backout=mode==EBridgeTrafficTest::Backout;
    auto *eastBlocker=approaches ? nullptr : blockers.front()->m_PosX>400.f ? blockers.front() : blockers.back();
    const CPoint blockEast=bent ? CPoint(51,75) : CPoint(48,58);
    const CPoint clearEast=bent ? CPoint(backout ? 55 : 61,75) : CPoint(48,68);
    bool closedInside=false,backedOut=false,opposingPassed=false,reopened=false,retained=true;
    bool traversedBend=false;
    D3DXVECTOR2 reversePrevious(0,0),reverseDistance(0,0);
    const int limit=bent ? 14000 : 8500;
    for (int tick=0;tick<limit && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        if (!approaches && tick==clearTick) {
            auto *westBlocker=eastBlocker==blockers.front() ? blockers.back() : blockers.front();
            westBlocker->MoveTo(westBlocker->GetMapPosX(),45,EBridgeGoalSurface::Upper);
            eastBlocker->MoveTo(clearEast.x,clearEast.y,EBridgeGoalSurface::Upper);
        }
        if (mode==EBridgeTrafficTest::Cancel && tick==interruptAt+resumeDelay && interrupted)
            send(*interrupted);
        form.Takt(10);
        int directions=0,insideCount=0;
        arrived=entered=departures[0]=departures[1]=0;
        for (auto &order : crossing) {
            entered+=int(order.entered);
            auto *obj=order.core->m_Object;
            if (!obj || !obj->IsLiveRobot()) {
                lost|=&order==interrupted && mode==EBridgeTrafficTest::Loss;
                continue;
            }
            auto *robot=obj->AsRobot();
            if (robot->m_BridgeLower) {
                traversedBend|=robot->m_PosY>680.f && robot->m_PosX>455.f;
                if (!order.entered) ++entered;
                order.entered=true;
                premature|=!approaches && tick<clearTick;
                directions|=order.direction>0 ? 1 : 2;
                ++insideCount;
                const bool atInterruption=bent ? robot->m_PosY>=650.f && robot->m_PosX>455.f :
                    robot->m_PosX>355.f && robot->m_PosX<455.f;
                if (!approaches && mode!=EBridgeTrafficTest::Crossing && !interrupted && atInterruption &&
                    (!backout || order.direction>0)) {
                    interrupted=&order;
                    interruptAt=tick;
                    if (backout) {
                        reversePrevious={robot->m_PosX,robot->m_PosY};
                        eastBlocker->MoveTo(blockEast.x,blockEast.y,EBridgeGoalSurface::Upper);
                    }
                    else if (mode==EBridgeTrafficTest::Loss) robot->MustDie();
                    else {
                        robot->StopMoving();
                        CPoint unused;
                        canceled=!robot->GetMoveToCoords(unused);
                    }
                }
            }
            if (backout && &order==interrupted) {
                closedInside|=robot->m_BridgeLower && (bent ? eastBlocker->m_PosX<551.f : eastBlocker->m_PosY<645.f);
                const D3DXVECTOR2 position(robot->m_PosX,robot->m_PosY),step=position-reversePrevious;
                reversePrevious=position;
                const D3DXVECTOR2 heading(robot->m_Forward.x,robot->m_Forward.y);
                if (closedInside && !backedOut && robot->m_BridgeLower && D3DXVec2Dot(&step,&heading)<-0.7f*D3DXVec2Length(&step)) {
                    reverseDistance.x+=max(0.f,-step.x);
                    reverseDistance.y+=max(0.f,-step.y);
                }
                backedOut|=closedInside && !robot->m_BridgeLower && robot->m_PosX<315.f;
                CPoint goal;
                if (POW2(robot->m_PosX-(order.goal.x+2)*GLOBAL_SCALE_MOVE)+
                    POW2(robot->m_PosY-(order.goal.y+2)*GLOBAL_SCALE_MOVE)>4.f)
                    retained&=robot->GetMoveToCoords(goal) && goal==order.goal;
            }
            if (backout && backedOut && !reopened && order.direction<0 && robot->m_BridgeLower) {
                opposingPassed=true;
                reopened=true;
                eastBlocker->MoveTo(clearEast.x,clearEast.y,EBridgeGoalSurface::Upper);
            }
            if (!robot->m_BridgeLower && order.entered && !robot->FindOrderLikeThat(ROT_MOVE_TO) &&
                POW2(robot->m_PosX-(order.goal.x+2)*GLOBAL_SCALE_MOVE)+
                POW2(robot->m_PosY-(order.goal.y+2)*GLOBAL_SCALE_MOVE)<=4.f) {
                ++arrived;
                ++departures[order.direction>0 ? 0 : 1];
            }
        }
        overlap|=directions==3;
        peakInside=max(insideCount,peakInside);
        if (canceled && tick>interruptAt && tick<interruptAt+resumeDelay && insideCount==1 && entered==1) {
            auto *occupant=interrupted->core->m_Object;
            if (occupant && occupant->IsLiveRobot() && occupant->AsRobot()->m_BridgeLower) ++blockedAfterCancel;
        }
        const int expected=mode==EBridgeTrafficTest::Loss ? 3 : 4;
        if (arrived==expected) break;
    }
    fprintf(log.get(),"Tunnel traffic: entered=%d arrived=%d east=%d west=%d premature=%d overlap=%d peak_inside=%d canceled=%d blocked_after_cancel=%d lost=%d\n",
        entered,arrived,departures[0],departures[1],premature,overlap,peakInside,canceled,blockedAfterCancel,lost);
    if (backout)
        fprintf(log.get(),"Tunnel backout: closed_inside=%d backed_out=%d opposing_passed=%d reopened=%d retained=%d reverse_x=%.1f reverse_y=%.1f\n",
            closedInside,backedOut,opposingPassed,reopened,retained,reverseDistance.x,reverseDistance.y);
    if (bent)
        fprintf(log.get(),"Bent tunnel: chassis_mask=%d traversed_bend=%d\n",chassisMask,traversedBend);
    const int expected=mode==EBridgeTrafficTest::Loss ? 3 : 4;
    return arrived==expected && departures[0]>0 && departures[1]>0 &&
        !premature && !overlap && peakInside==1 &&
        (!bent || traversedBend) &&
        (mode!=EBridgeTrafficTest::Cancel || (canceled && blockedAfterCancel==resumeDelay-1)) &&
        (mode!=EBridgeTrafficTest::Loss || lost) &&
        (!backout || (closedInside && backedOut && opposingPassed && reopened && retained &&
            reverseDistance.x>=30.f && (!bent || reverseDistance.y>=20.f))) ? 0 : 1;
}

enum class EBridgePocketTest { Crossing, Resume, Blocked, Multiple, MultipleOccupied };

static int TestBridgePassingPocket(CFormMatrixGame &form,const wchar_t *report,EBridgePocketTest mode)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    using Ref=std::unique_ptr<SObjectCore,decltype(releaseCore)>;
    struct Crossing { Ref core; CPoint goal; int direction; int visitedPockets=0; bool entered=false; };
    const bool multiple=mode==EBridgePocketTest::Multiple || mode==EBridgePocketTest::MultipleOccupied;
    std::vector<Crossing> crossings;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (!obj->IsLiveRobot() || obj->GetSide()!=g_MatrixMap->PlayerSideId()) continue;
        auto *robot=obj->AsRobot();
        const bool eastbound=robot->m_PosX<400.f;
        const bool leader=eastbound ? robot->m_PosX>200.f : robot->m_PosX<(multiple ? 1000.f : 760.f);
        const int eastGoal=(multiple ? 105 : 82)-(leader ? 0 : 5);
        crossings.push_back({Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore),
            eastbound ? CPoint(eastGoal,60) : CPoint(leader ? 12 : 17,55),eastbound ? 1 : -1});
    }
    if (crossings.size()!=4) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore { ~Restore() { g_MatrixMap->m_NavigationTestDirectOrders=false; } } restore;
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    const auto send=[](Crossing &order) {
        order.core->m_Object->AsRobot()->MoveTo(order.goal.x,order.goal.y,EBridgeGoalSurface::Automatic);
    };
    for (auto &order : crossings) send(order);

    int arrived=0,peakLower=0,peakWest=0,peakEast=0,peakMiddle=0,waitedBesideMiddle=0;
    bool metInPocket=false,cancelled=false,resumed=false;
    bool backedOut=false,retained=true;
    Crossing *enteredEastThroat=nullptr;
    Crossing *paused=nullptr;
    int resumeAt=0;
    float nearest=1000.f;
    std::vector<D3DXVECTOR2> lowerPositions[2];
    // Measure both throats and the open part of the room in world coordinates.
    for (int tick=0;tick<16000 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        if (paused && tick==resumeAt) {
            send(*paused);
            resumed=true;
        }
        form.Takt(10);
        arrived=0;
        int lower=0,west=0,east=0,middle=0,directionsInPocket[2]={};
        for (auto &positions : lowerPositions) positions.clear();
        for (auto &order : crossings) {
            auto *object=order.core->m_Object;
            if (!object || !object->IsLiveRobot()) return 1;
            auto *robot=object->AsRobot();
            if (robot->m_BridgeLower) {
                order.entered=true;
                ++lower;
                lowerPositions[order.direction>0].emplace_back(robot->m_PosX,robot->m_PosY);
                if (robot->m_PosX<440.f) ++west;
                else if (robot->m_PosX>(multiple ? 780.f : 550.f)) ++east;
                else if (multiple && robot->m_PosX>550.f && robot->m_PosX<670.f) ++middle;
                else {
                    const int room=multiple && robot->m_PosX>=670.f;
                    order.visitedPockets|=1<<room;
                    directionsInPocket[room]|=order.direction>0 ? 1 : 2;
                    if (mode==EBridgePocketTest::MultipleOccupied && paused && !resumed &&
                        room==1 && order.direction<0 && robot->m_PosY<575.f) ++waitedBesideMiddle;
                }
                if (mode==EBridgePocketTest::Resume && !paused && order.direction>0 && robot->m_PosX>490.f &&
                    robot->m_PosX<510.f && robot->m_PosY>620.f) {
                    robot->StopMoving();
                    cancelled=!robot->FindOrderLikeThat(ROT_MOVE_TO);
                    paused=&order;
                    resumeAt=tick+50;
                }
                if (mode==EBridgePocketTest::MultipleOccupied && !paused && order.direction>0 &&
                    robot->m_PosX>610.f && robot->m_PosX<645.f) {
                    robot->StopMoving();
                    cancelled=!robot->FindOrderLikeThat(ROT_MOVE_TO);
                    paused=&order;
                    resumeAt=tick+500;
                }
                if (mode==EBridgePocketTest::Blocked && order.direction>0) {
                    if (!enteredEastThroat && robot->m_PosX>575.f) enteredEastThroat=&order;
                    if (enteredEastThroat==&order) {
                        backedOut|=robot->m_PosX<510.f && robot->m_PosY>620.f;
                        CPoint goal;
                        retained&=robot->GetMoveToCoords(goal) && goal==order.goal;
                    }
                }
            } else if (order.entered && !robot->FindOrderLikeThat(ROT_MOVE_TO) &&
                POW2(robot->m_PosX-(order.goal.x+2)*GLOBAL_SCALE_MOVE)+
                POW2(robot->m_PosY-(order.goal.y+2)*GLOBAL_SCALE_MOVE)<=4.f) ++arrived;
        }
        for (const auto &a : lowerPositions[0]) for (const auto &b : lowerPositions[1])
            nearest=min(nearest,sqrtf(POW2(a.x-b.x)+POW2(a.y-b.y)));
        metInPocket|=directionsInPocket[0]==3 || directionsInPocket[1]==3;
        peakLower=max(peakLower,lower);
        peakWest=max(peakWest,west);
        peakEast=max(peakEast,east);
        peakMiddle=max(peakMiddle,middle);
        if (arrived==int(crossings.size())) break;
    }
    const int expectedPockets=multiple ? 3 : 1;
    const bool visitedPockets=std::all_of(crossings.begin(),crossings.end(),
        [expectedPockets](const Crossing &order) {return order.visitedPockets==expectedPockets;});
    fprintf(log.get(),"Tunnel passing pocket: arrived=%d peak_lower=%d peak_west=%d peak_east=%d met=%d spacing=%.1f cancelled=%d resumed=%d backed_out=%d retained=%d peak_middle=%d visited_pockets=%d waiting_ticks=%d\n",
        arrived,peakLower,peakWest,peakEast,metInPocket,nearest,cancelled,resumed,backedOut,retained,peakMiddle,
        visitedPockets,waitedBesideMiddle);
    return arrived==4 && peakWest==1 && peakEast==1 && (!multiple || peakMiddle==1) &&
        visitedPockets && metInPocket && nearest>=2.f*COLLIDE_BOT_R-1.f &&
        (mode!=EBridgePocketTest::Resume || (cancelled && resumed)) &&
        (mode!=EBridgePocketTest::Blocked || (backedOut && retained)) &&
        (mode!=EBridgePocketTest::MultipleOccupied || (cancelled && resumed && waitedBesideMiddle>0)) ? 0 : 1;
}

static int TestBridgeJunction(CFormMatrixGame &form,const wchar_t *report,bool interrupt,bool fourArms,bool linked)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    using Ref=std::unique_ptr<SObjectCore,decltype(releaseCore)>;
    struct Crossing { Ref core; CPoint goal; int entrance; bool entered=false; };
    std::vector<Crossing> crossings;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (!obj->IsLiveRobot() || obj->GetSide()!=g_MatrixMap->PlayerSideId()) continue;
        const auto *robot=obj->AsRobot();
        const int entrance=robot->m_PosY<300.f ? 3 : robot->m_PosY>900.f ? 2 : robot->m_PosX>650.f ? 1 : 0;
        const CPoint goal=entrance==3 ? CPoint(linked ? 71 : 49,33) : entrance==2 ? CPoint(49,80) :
            entrance==1 ? CPoint(12,55) : CPoint(linked ? 98 : 82,60);
        crossings.push_back({Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore),goal,entrance});
    }
    if (crossings.size()!=(fourArms ? 4u : 3u)) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore { ~Restore() { g_MatrixMap->m_NavigationTestDirectOrders=false; } } restore;
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    const auto send=[](Crossing &order,EBridgeGoalSurface surface) {
        order.core->m_Object->AsRobot()->MoveTo(order.goal.x,order.goal.y,surface);
    };
    for (auto &order : crossings) send(order,order.entrance>=2 ? EBridgeGoalSurface::Lower : EBridgeGoalSurface::Automatic);

    int arrived=0,peakJunction=0,peakSecondJunction=0,stoppedUntil=-1,occupiedTicks=0;
    bool independent=false,branchReady=false,turnIssued=false,stopped=false,resumed=false,turnedWest=false;
    bool northTurn=false,northPassed=false,throughFirst=false,throughSecond=false;
    Crossing *paused=nullptr;
    for (int tick=0;tick<20000 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        if (paused && tick==stoppedUntil) {
            send(*paused,EBridgeGoalSurface::Automatic);
            resumed=true;
        }
        form.Takt(10);
        arrived=0;
        int junction=0,secondJunction=0;
        bool horizontalLower=false,southLower=false;
        Crossing *branch=nullptr;
        for (auto &order : crossings) {
            auto *object=order.core->m_Object;
            if (!object || !object->IsLiveRobot()) return 1;
            auto *robot=object->AsRobot();
            const bool atGoal=!robot->FindOrderLikeThat(ROT_MOVE_TO) &&
                POW2(robot->m_PosX-(order.goal.x+2)*GLOBAL_SCALE_MOVE)+
                POW2(robot->m_PosY-(order.goal.y+2)*GLOBAL_SCALE_MOVE)<=4.f;
            if (robot->m_BridgeLower) {
                order.entered=true;
                const bool atJunction=robot->m_PosX>=440.f && robot->m_PosX<=560.f &&
                    robot->m_PosY>=510.f && robot->m_PosY<=690.f;
                const bool atSecond=linked && robot->m_PosX>=670.f && robot->m_PosX<=790.f &&
                    robot->m_PosY>=510.f && robot->m_PosY<=690.f;
                junction+=atJunction;
                secondJunction+=atSecond;
                if (order.entrance==0) {
                    throughFirst|=atJunction;
                    throughSecond|=throughFirst && atSecond;
                }
                if (order.entrance==2) {
                    branch=&order;
                    southLower=robot->m_PosY>=735.f;
                    branchReady|=!turnIssued && atGoal;
                    turnedWest|=turnIssued && robot->m_PosX<400.f;
                } else if (order.entrance==3) {
                    if (atGoal && !northTurn) {
                        order.goal=CPoint(linked ? 106 : 90,58);
                        send(order,EBridgeGoalSurface::Automatic);
                        northTurn=true;
                    }
                    northPassed|=northTurn && (linked ? atSecond : atJunction);
                } else {
                    horizontalLower=true;
                    if (interrupt && !paused && atJunction && robot->m_PosX>=490.f && robot->m_PosX<=530.f) {
                        robot->StopMoving();
                        stopped=!robot->FindOrderLikeThat(ROT_MOVE_TO);
                        paused=&order;
                        stoppedUntil=tick+350;
                    }
                    if (&order==paused && !resumed && atJunction) ++occupiedTicks;
                }
            } else if (order.entered && atGoal) ++arrived;
        }
        independent|=horizontalLower && southLower;
        peakJunction=max(peakJunction,junction);
        peakSecondJunction=max(peakSecondJunction,secondJunction);
        if (branch && branchReady && junction && !turnIssued) {
            branch->goal=CPoint(17,58);
            send(*branch,EBridgeGoalSurface::Automatic);
            turnIssued=true;
        }
        if (arrived==int(crossings.size())) break;
    }
    fprintf(log.get(),"Tunnel junction: arrived=%d peak_junction=%d second_peak=%d through_both=%d independent_arm=%d turn=%d north_passed=%d stopped=%d resumed=%d occupied_ticks=%d\n",
        arrived,peakJunction,peakSecondJunction,throughSecond,independent,turnedWest,northPassed,stopped,resumed,occupiedTicks);
    return arrived==int(crossings.size()) && peakJunction==1 && independent && turnedWest && (!fourArms || northPassed) &&
        (!linked || (peakSecondJunction==1 && throughSecond)) &&
        (!interrupt || (stopped && resumed && occupiedTicks==350)) ? 0 : 1;
}

static int TestLayerControl(CFormMatrixGame &form,const wchar_t *report)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    auto *side=g_MatrixMap->GetPlayerSide();
    CMatrixRobotAI *robot=nullptr;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (obj->IsLiveRobot() && obj->GetSide()==side->m_Id) robot=obj->AsRobot();
    }
    if (!robot) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore {
        CMatrixSideUnit *side;
        ~Restore() {
            if (side->GetArcadedObject()) side->SetArcadedObject(nullptr);
            g_MatrixMap->m_NavigationTestDirectOrders=false;
        }
    } restore{side};
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    robot->SetGroupLogic(-1);
    robot->MoveTo(54,56);
    form.Takt(10);
    robot->MoveTo(47,56,EBridgeGoalSurface::Lower);

    bool enteredManual=false,released=false,stayedLower=true,orderCleared=true,arrived=false;
    float idleDrift=0.f;
    int switchedAt=-1;
    const CPoint goal(56,56);
    D3DXVECTOR2 position(0,0);
    for (int tick=0;tick<8000 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        form.Takt(10);
        if (switchedAt<0 && robot->m_BridgeLower && robot->m_PosX>360.f && robot->FindOrderLikeThat(ROT_MOVE_TO)) {
            CPoint active(-1,-1);
            if (!robot->GetMoveToCoords(active) || abs(active.x-47)>1 || abs(active.y-56)>1) {
                fprintf(log.get(),"Unexpected active order anchor: %d,%d\n",active.x,active.y);
                return 1;
            }
            side->SetArcadedObject(robot);
            enteredManual=side->GetArcadedObject()==robot;
            switchedAt=tick;
            position={robot->m_PosX,robot->m_PosY};
        }
        if (switchedAt<0) continue;
        if (tick<switchedAt+110) {
            stayedLower&=robot->m_BridgeLower;
            orderCleared&=!robot->FindOrderLikeThat(ROT_MOVE_TO);
            idleDrift=max(idleDrift,sqrtf(POW2(robot->m_PosX-position.x)+POW2(robot->m_PosY-position.y)));
        }
        if (tick==switchedAt+50) {
            side->SetArcadedObject(nullptr);
            released=side->GetArcadedObject()==nullptr;
        }
        if (tick==switchedAt+110) {
            robot->SetGroupLogic(-1);
            robot->MoveTo(goal.x,goal.y,EBridgeGoalSurface::Upper);
        }
        if (tick>switchedAt+110 && !robot->m_BridgeLower && !robot->FindOrderLikeThat(ROT_MOVE_TO) &&
            POW2(robot->m_PosX-580.f)+POW2(robot->m_PosY-580.f)<=4.f) {
            arrived=true;
            break;
        }
    }
    fprintf(log.get(),"Layer control: entered_manual=%d released=%d stayed_lower=%d old_order_cleared=%d idle_drift=%.2f upper_arrived=%d\n",
        enteredManual,released,stayedLower,orderCleared,idleDrift,arrived);
    return enteredManual && released && stayedLower && orderCleared && idleDrift<2.f && arrived ? 0 : 1;
}

static int TestGroundBackout(CFormMatrixGame &form,const wchar_t *report,bool rearBlocked)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    CMatrixRobotAI *robot=nullptr;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (obj->IsLiveRobot() && obj->GetSide()==g_MatrixMap->PlayerSideId()) robot=obj->AsRobot();
    }
    if (!robot) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore { ~Restore() { g_MatrixMap->m_NavigationTestDirectOrders=false; } } restore;
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    robot->SetGroupLogic(-1);
    const CPoint goal(45,32);
    robot->MoveTo(goal.x,goal.y,EBridgeGoalSurface::Upper);

    float reverseDistance=0.f;
    bool entered=false,parked=false,arrived=false,retained=true;
    D3DXVECTOR2 previous(robot->m_PosX,robot->m_PosY);
    for (int tick=0;tick<6500 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        form.Takt(10);
        const D3DXVECTOR2 position(robot->m_PosX,robot->m_PosY),step=position-previous;
        const D3DXVECTOR2 heading(robot->m_Forward.x,robot->m_Forward.y);
        previous=position;
        entered|=position.x>245.f && position.x<360.f && fabsf(position.y-340.f)<20.f;
        if (entered && !parked && step.x<0.f && D3DXVec2Dot(&step,&heading)<-0.7f*D3DXVec2Length(&step))
            reverseDistance-=step.x;
        parked|=entered && position.x<185.f && fabsf(position.y-340.f)>44.f;
        arrived=!robot->FindOrderLikeThat(ROT_MOVE_TO) && POW2(position.x-470.f)+POW2(position.y-340.f)<=4.f;
        if (arrived) break;
        CPoint active;
        retained&=robot->GetMoveToCoords(active) && active==goal;
    }
    fprintf(log.get(),"Ground backout: entered=%d parked=%d reverse=%.1f retained=%d arrived=%d\n",
        entered,parked,reverseDistance,retained,arrived);
    const bool safeRecovery=rearBlocked ? (!parked && reverseDistance<25.f) : (parked && reverseDistance>=40.f);
    return entered && safeRecovery && retained && arrived ? 0 : 1;
}

static int TestLaneDiplomacy(CFormMatrixGame &form,const wchar_t *report,bool allied)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    CMatrixRobotAI *mover=nullptr,*blocker=nullptr;
    const int player=g_MatrixMap->PlayerSideId();
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (obj->IsLiveRobot() && obj->GetSide()==player) mover=obj->AsRobot();
    }
    if (!mover || g_MatrixMap->AreBattleAllies(player,2)!=allied || mover->GetWeaponCount()) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore { ~Restore() { g_MatrixMap->m_NavigationTestDirectOrders=false; } } restore;
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    D3DXVECTOR2 initial(0,0);
    mover->SetGroupLogic(-1);
    mover->MoveTo(27,43);

    float blockerTravel=0.f,nearest=1000.f,overlap=0.f;
    bool arrived=false,reachedBlocker=false;
    for (int tick=0;tick<1400 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        form.Takt(10);
        if (!blocker) {
            for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
                if (!obj->IsLiveRobot() || obj->GetSide()!=2) continue;
                blocker=obj->AsRobot();
                initial={blocker->m_PosX,blocker->m_PosY};
                break;
            }
            if (!blocker) continue;
        }
        blockerTravel=max(blockerTravel,sqrtf(POW2(blocker->m_PosX-initial.x)+POW2(blocker->m_PosY-initial.y)));
        const D3DXVECTOR2 offset(mover->m_PosX-blocker->m_PosX,mover->m_PosY-blocker->m_PosY);
        const float spacing=D3DXVec2Length(&offset);
        nearest=min(nearest,spacing);
        const MatrixRobotCollision::Pair pair(
            MatrixRobotCollision::Prism(mover->m_Forward.x,mover->m_Forward.y,COLLIDE_BOT_R),
            MatrixRobotCollision::Prism(blocker->m_Forward.x,blocker->m_Forward.y,COLLIDE_BOT_R));
        overlap=max(overlap,pair.ContactDistance(offset)-spacing);
        reachedBlocker|=nearest<2.f*COLLIDE_BOT_R+10.f;
        arrived=!mover->FindOrderLikeThat(ROT_MOVE_TO) &&
            POW2(mover->m_PosX-290.f)+POW2(mover->m_PosY-450.f)<=4.f;
        if (arrived) break;
    }
    fprintf(log.get(),"Lane diplomacy: allied=%d arrived=%d approached=%d blocker_travel=%.1f spacing=%.1f overlap=%.2f\n",
        allied,arrived,reachedBlocker,blockerTravel,nearest,overlap);
    return allied ? (arrived && blockerTravel>=25.f ? 0 : 1) :
        (reachedBlocker && blockerTravel<=2.f && overlap<=1.f ? 0 : 1);
}

enum class EBridgeCombatTest { DirectedFire, DirectedFireLoss, Faction, Reinforcements };

static int TestBridgeCombat(CFormMatrixGame &form,const wchar_t *report,EBridgeCombatTest mode)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    using Ref=std::unique_ptr<SObjectCore,decltype(releaseCore)>;
    struct Member {
        Ref core;
        int group,direction;
        D3DXVECTOR2 position;
        float hp;
        bool entered=false,lower=false,shotMoving=false,hitInside=false,hit=false,arrived=false;
    };
    struct Opponent { Ref core; D3DXVECTOR2 initial; bool moved=false,fired=false; };
    const bool reinforces=mode==EBridgeCombatTest::Reinforcements;
    const bool faction=mode==EBridgeCombatTest::Faction || reinforces;
    const bool casualty=mode==EBridgeCombatTest::DirectedFireLoss;
    const int columnSize=faction ? 4 : 2;
    std::vector<Member> robots;
    std::vector<Opponent> opponents;
    std::vector<Ref> turrets;
    CMatrixBuilding *base=nullptr;
    auto *side=g_MatrixMap->GetPlayerSide();
    int counts[2]={};
    constexpr int firstGroup=MAX_LOGIC_GROUP-2;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (obj->GetSide()!=side->m_Id) {
            if (faction && g_MatrixMap->AreBattleOpponents(side->m_Id,obj->GetSide())) {
                if (obj->IsLiveRobot()) {
                    const auto *robot=obj->AsRobot();
                    opponents.push_back({Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore),{robot->m_PosX,robot->m_PosY}});
                } else if (obj->IsLiveActiveCannon()) {
                    turrets.push_back(Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore));
                }
            }
            continue;
        }
        if (obj->IsLiveRobot()) {
            auto *robot=obj->AsRobot();
            const int direction=robot->m_PosX<320.f ? 0 : 1;
            robots.push_back({Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore),firstGroup+direction,direction,
                {robot->m_PosX,robot->m_PosY},robot->GetHitPoint()});
            ++counts[direction];
        } else if (!faction && obj->IsLiveActiveCannon()) {
            turrets.push_back(Ref(obj->GetCore(DEBUG_CALL_INFO),releaseCore));
        } else if (obj->IsLiveBuilding() && obj->IsBase()) {
            base=obj->AsBuilding();
        }
    }
    if (counts[0]!=columnSize || counts[1]!=columnSize ||
        turrets.size()!=(faction ? 1 : 2) || (faction && opponents.size()!=4) || (reinforces && !base)) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    for (auto &member : robots) member.core->m_Object->AsRobot()->SetGroupLogic(member.group);
    for (int i=0;i<2;++i) {
        const int group=firstGroup+i;
        side->m_PlayerGroup[group].m_RobotCnt=counts[i];
        CPoint target=i==0 ? (faction ? CPoint(57,112) : CPoint(54,99)) :
                             (faction ? CPoint(11,45) : CPoint(16,54));
        const D3DXVECTOR2 heading=i==0 ? D3DXVECTOR2(0,1) : D3DXVECTOR2(-1,0);
        side->PGOrderMoveTo(group,target,&heading,EBridgeGoalSurface::Automatic,EPlayerMoveMode::AttackMove);
    }

    Member *firstInside=nullptr;
    CMatrixRobotAI *turretTarget=nullptr;
    bool lostInside=false,detourInside=false,autonomousTurretFire=false;
    const D3DXVECTOR2 assembly(670,1080);
    Ref reinforcement(nullptr,releaseCore);
    bool produced=false,reinforcementLower=false,reinforcementArrived=false;
    int peakInside=0,arrived[2]={},losses=0;
    const int limit=faction ? 24000 : 16000;
    for (int tick=0;tick<limit && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        if (reinforces && tick==250) {
            SSpecialBot design{};
            design.m_Team=-1;
            design.m_Chassis.m_nKind=RUK_CHASSIS_TRACK;
            design.m_Chassis.m_nType=MRT_CHASSIS;
            design.m_Armor.m_Unit.m_nKind=RUK_ARMOR_PASSIVE;
            design.m_Armor.m_Unit.m_nType=MRT_ARMOR;
            design.m_Weapon[0].m_Unit.m_nKind=RUK_WEAPON_MACHINEGUN;
            design.m_Weapon[0].m_Unit.m_nType=MRT_WEAPON;
            if (!design.ApplyPartRestrictions()) return 2;
            auto *queued=design.GetRobot({base->m_Pos.x,base->m_Pos.y,base->GetFloorZ()},side->m_Id);
            queued->SetBase(base);
            base->m_BS.AddItem(queued);
            reinforcement.reset(queued->GetCore(DEBUG_CALL_INFO));
        }
        form.Takt(10);
        int inside=0;
        CMatrixRobotAI *occupant=nullptr;
        losses=arrived[0]=arrived[1]=0;
        for (auto &member : robots) {
            auto *obj=member.core->m_Object;
            if (!obj || !obj->IsLiveRobot()) {
                ++losses;
                if (&member==firstInside && member.lower) lostInside=true;
                continue;
            }
            auto *robot=obj->AsRobot();
            member.lower=robot->m_BridgeLower;
            if (member.lower) {
                ++inside;
                occupant=robot;
                member.entered=true;
                detourInside|=robot->m_AttackMoveSlot.x>=0;
                if (!firstInside) {
                    firstInside=&member;
                    if (casualty) {
                        // The fatal hit still comes from a simulated enemy projectile.
                        robot->InitMaxHitpoint(20.f);
                        member.hp=robot->GetHitPoint();
                    }
                }
                member.hitInside|=robot->GetHitPoint()<member.hp;
                const bool moved=POW2(robot->m_PosX-member.position.x)+POW2(robot->m_PosY-member.position.y)>0.01f;
                if (moved && robot->m_AttackMoveFiring) for (int weapon=0;weapon<robot->GetWeaponCount();++weapon) {
                    const auto &gun=robot->GetWeapon(weapon);
                    member.shotMoving|=gun.ActiveDirectWeapon() && gun.m_Heat>0;
                }
            }
            member.hit|=robot->GetHitPoint()<member.hp;
            member.hp=robot->GetHitPoint();
            member.position={robot->m_PosX,robot->m_PosY};
            const auto *env=robot->GetEnv();
            const CPoint slot=env->m_Place>=0 ? g_MatrixMap->m_RN.GetPlace(env->m_Place)->m_Pos : env->m_PlaceAdd;
            constexpr int half=ROBOT_MOVECELLS_PER_SIZE/2;
            member.arrived=member.entered && !member.lower && slot.x>=0 && slot.y>=0 &&
                !robot->FindOrderLikeThat(ROT_MOVE_TO) &&
                POW2(robot->m_PosX-(slot.x+half)*GLOBAL_SCALE_MOVE)+
                POW2(robot->m_PosY-(slot.y+half)*GLOBAL_SCALE_MOVE)<=4.f;
            arrived[member.direction]+=member.arrived;
        }
        if (faction && !autonomousTurretFire) {
            auto *obj=turrets.front()->m_Object;
            if (obj && obj->IsLiveActiveCannon()) {
                const auto *cannon=obj->AsCannon();
                for (int weapon=0;weapon<cannon->m_WeaponCnt;++weapon) {
                    const auto *gun=cannon->m_Weapons[weapon];
                    autonomousTurretFire|=gun && gun->IsFire();
                }
            }
        } else if (!faction && occupant!=turretTarget) {
            turretTarget=occupant;
            // Exercise live weapons during passage, then let the column re-form beyond the mouth.
            for (const auto &turret : turrets) {
                if (!turret->m_Object || !turret->m_Object->IsLiveActiveCannon()) continue;
                auto *cannon=turret->m_Object->AsCannon();
                cannon->SetSide(occupant ? 2 : side->m_Id);
                cannon->SetOrderedTarget(occupant);
            }
        }
        for (auto &enemy : opponents) {
            auto *obj=enemy.core->m_Object;
            if (!obj || !obj->IsLiveRobot()) continue;
            const auto *robot=obj->AsRobot();
            inside+=robot->m_BridgeLower;
            enemy.moved|=POW2(robot->m_PosX-enemy.initial.x)+POW2(robot->m_PosY-enemy.initial.y)>POW2(40.f);
            for (int weapon=0;weapon<robot->GetWeaponCount() && !enemy.fired;++weapon) {
                const auto &gun=robot->GetWeapon(weapon);
                enemy.fired=gun.ActiveDirectWeapon() && gun.m_Heat>0;
            }
        }
        if (reinforcement && reinforcement->m_Object && reinforcement->m_Object->IsLiveRobot()) {
            auto *robot=reinforcement->m_Object->AsRobot();
            if (!produced && !robot->GetBase() && robot->m_CurrState==ROBOT_SUCCESSFULLY_BUILD) {
                const int group=side->RobotToLogicGroup(robot);
                if (group<0) return 1;
                constexpr int half=ROBOT_MOVECELLS_PER_SIZE/2;
                CPoint goal(Float2Int(assembly.x/GLOBAL_SCALE_MOVE)-half,Float2Int(assembly.y/GLOBAL_SCALE_MOVE)-half);
                side->PGOrderMoveTo(group,goal,nullptr,EBridgeGoalSurface::Automatic,EPlayerMoveMode::AttackMove);
                produced=true;
            }
            reinforcementLower|=produced && robot->m_BridgeLower;
            inside+=robot->m_BridgeLower;
            reinforcementArrived|=reinforcementLower && !robot->m_BridgeLower && !robot->FindOrderLikeThat(ROT_MOVE_TO) &&
                POW2(robot->m_PosX-assembly.x)+POW2(robot->m_PosY-assembly.y)<=4.f;
        }
        peakInside=max(inside,peakInside);
        if (arrived[0]+arrived[1]+losses==int(robots.size()) && (!reinforces || reinforcementArrived)) break;
    }
    int shots=0,hits=0,damage=0,entered=0;
    for (const auto &member : robots) {
        shots+=member.shotMoving;
        hits+=member.hitInside;
        damage+=member.hit;
        entered+=member.entered;
        fprintf(log.get(),"Combat column robot: group=%d entered=%d shot_moving=%d hit_inside=%d arrived=%d at=%.1f,%.1f hp=%.1f\n",
            member.group,member.entered,member.shotMoving,member.hitInside,member.arrived,
            member.position.x,member.position.y,member.hp);
    }
    fprintf(log.get(),"Bent tunnel combat: east=%d west=%d losses=%d loss_inside=%d moving_fire=%d hit_inside=%d peak_inside=%d detour_inside=%d\n",
        arrived[0],arrived[1],losses,lostInside,shots,hits,peakInside,detourInside);
    if (faction) {
        int enemyMoved=0,enemyFired=0;
        for (const auto &enemy : opponents) {
            enemyMoved+=enemy.moved;
            enemyFired+=enemy.fired;
        }
        fprintf(log.get(),"Faction battle: entered=%d damaged=%d enemies_moved=%d enemies_fired=%d autonomous_turret_fire=%d\n",
            entered,damage,enemyMoved,enemyFired,autonomousTurretFire);
        if (reinforces) fprintf(log.get(),"Reinforcement: produced=%d crossed=%d assembly_arrived=%d\n",
            produced,reinforcementLower,reinforcementArrived);
        return arrived[0]>=2 && arrived[1]>=2 && arrived[0]+arrived[1]+losses==int(robots.size()) &&
            entered>=6 && damage>0 && shots>0 && enemyMoved>=2 && enemyFired>0 &&
            autonomousTurretFire && peakInside==1 && !detourInside && (!reinforces || reinforcementArrived) ? 0 : 1;
    }
    const int expected=casualty ? 1 : 0;
    return arrived[0]>0 && arrived[1]>0 && arrived[0]+arrived[1]==4-expected && losses==expected &&
        peakInside==1 && !detourInside && shots>0 && (hits>0 || lostInside) &&
        (!casualty || lostInside) ? 0 : 1;
}

static int TestGroundOrders(CFormMatrixGame &form,const wchar_t *report,EGroundOrderTest mode)
{
    const bool deck=mode==EGroundOrderTest::Deck;
    const bool attackPortal=mode==EGroundOrderTest::AttackPortal;
    const bool attackChamber=mode==EGroundOrderTest::AttackChamber;
    const bool attackDetour=attackPortal || attackChamber || mode==EGroundOrderTest::AttackDetour;
    const bool attackTunnel=mode==EGroundOrderTest::AttackTunnel;
    const bool attackMove=attackDetour || attackTunnel || mode==EGroundOrderTest::AttackMove;
    const bool ramp=mode==EGroundOrderTest::Ramp;
    const bool merge=mode==EGroundOrderTest::FormationMerge;
    const bool formation=mode==EGroundOrderTest::Formation || merge;
    const bool layeredSheltered=mode==EGroundOrderTest::LayeredSheltered;
    const bool sheltered=mode==EGroundOrderTest::Sheltered || layeredSheltered;
    const bool stress=mode==EGroundOrderTest::Stress;
    const bool measureLaunch=formation || stress;
    using File=std::unique_ptr<FILE,decltype(&fclose)>;
    File log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    wchar_t file[MAX_PATH];
    const DWORD length=GetEnvironmentVariableW(L"PB_GROUND_ORDERS",file,_countof(file));
    if (!length || length>=_countof(file)) return 2;
    File instructions(_wfopen(file,L"r"),&fclose);
    if (!instructions) return 2;

    struct ReleaseCore {
        void operator()(SObjectCore *core) const { core->Release(); }
    };
    struct Order {
        int tick, x, y;
        std::unique_ptr<SObjectCore,ReleaseCore> robot;
        D3DXVECTOR3 local{0,0,0};
        D3DXVECTOR3 initial{0,0,0};
        int floor=0;
        int firstMotion=-1;
        int pocketHeat=-1;
        bool detoured=false, detourFired=false, detourEnded=false;
        bool enteredTunnel=false, leftTunnel=false, firedInTunnel=false, reachedPocket=false;
    };
    std::vector<Order> orders;
    constexpr int stressRobots=500;
    constexpr int formationRobots=50;
    int ticks;
    if (fscanf_s(instructions.get(),"%d",&ticks)!=1 || ticks<1 || ticks>8000) return 2;
    int tick,x,y,read;
    float spawnX,spawnY;
    while ((read=fscanf_s(instructions.get(),"%d%f%f%d%d",&tick,&spawnX,&spawnY,&x,&y))==5) {
        if (orders.size()>=size_t(stress ? stressRobots : 256) || (stress && tick!=0) ||
            tick<(deck ? -1 : 0) || tick>=ticks || (x<0 || y<0) ||
            x>g_MatrixMap->m_SizeMove.x-ROBOT_MOVECELLS_PER_SIZE ||
            y>g_MatrixMap->m_SizeMove.y-ROBOT_MOVECELLS_PER_SIZE) return 2;
        CMatrixRobotAI *robot=nullptr;
        float distance=25.f;
        for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
            if (!obj->IsLiveRobot() || (!stress && obj->GetSide()!=g_MatrixMap->PlayerSideId())) continue;
            auto *candidate=obj->AsRobot();
            const float d=POW2(candidate->m_PosX-spawnX)+POW2(candidate->m_PosY-spawnY);
            if (d>=distance) continue;
            robot=candidate;
            distance=d;
        }
        if (!robot) {
            fprintf(log.get(),"No eligible robot near %.1f,%.1f\n",spawnX,spawnY);
            return 2;
        }
        if (layeredSheltered) robot->InitMaxHitpoint(50000.f);
        orders.push_back({tick,x,y,std::unique_ptr<SObjectCore,ReleaseCore>(robot->GetCore(DEBUG_CALL_INFO))});
        orders.back().initial={robot->m_PosX,robot->m_PosY,0.f};
    }
    if (read!=EOF || orders.empty() || (stress && orders.size()!=stressRobots)) return 2;
    constexpr int testGroup=MAX_LOGIC_GROUP-1;
    const bool grouped=deck || attackMove || formation;
    const bool chamberPair=attackChamber && orders.size()==2;
    int groupTick=-1,groupCount=0;
    CPoint groupTarget(-1,-1);
    if (grouped) {
        for (const auto &order : orders) {
            if (order.tick<0) continue;
            if (groupTick<0) {
                groupTick=order.tick;
                groupTarget=CPoint(order.x,order.y);
            }
            if (order.tick!=groupTick || order.x!=groupTarget.x || order.y!=groupTarget.y) return 2;
            ++groupCount;
        }
        if (groupCount<((attackTunnel || attackChamber) ? 1 : 2) || (formation && groupCount!=formationRobots)) return 2;
    }
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct RestoreSideOrders {
        bool &disabled;
        ~RestoreSideOrders() { disabled=false; }
    } restoreSideOrders{g_MatrixMap->m_NavigationTestDirectOrders};
    g_MatrixMap->m_NavigationTestDirectOrders=stress || sheltered;

    LARGE_INTEGER frequency{};
    const bool timing=QueryPerformanceFrequency(&frequency) && frequency.QuadPart>0;
    auto &scheduler=g_MatrixMap->m_BridgeUnderpasses;
    struct MeasureQueue {
        CMatrixBridgeUnderpass &scheduler;
        ~MeasureQueue() { scheduler.MeasureRouteQueue(false); }
    } resetMeasurement{scheduler};
    scheduler.MeasureRouteQueue(measureLaunch && timing);
    std::vector<LONGLONG> samples,searchSamples;
    if (timing) samples.reserve(ticks);
    size_t queuePeak=0,searchWork=0;
    const int simStart=g_MatrixMap->GetTime();
    bool engaged=false, unengagedMoved=false, resumed=false;
    bool sharedPocket=false,duplicatePocket=false;
    for (int step=0;step<ticks && !FLAG(g_Flags,GFLAG_EXITLOOP);++step) {
        if (grouped && step==groupTick) {
            auto *player=g_MatrixMap->GetPlayerSide();
            int mergingCount=0;
            for (auto &order : orders) {
                if (!order.robot->m_Object || !order.robot->m_Object->IsLiveRobot()) return 1;
                auto *robot=order.robot->m_Object->AsRobot();
                if (deck) {
                    order.initial={robot->m_PosX,robot->m_PosY,robot->NavigationFloorZ()};
                    order.local={robot->m_PosX,robot->m_PosY,0.f};
                    order.floor=g_MatrixMap->SceneRobotGoalLocal(robot->m_SceneFloor,order.local);
                    if (!order.floor) {
                        fputs("Robot did not board the scripted deck.\n",log.get());
                        return 1;
                    }
                }
                if (order.tick>=0) {
                    const bool second=(merge && order.initial.y>800.f) || (chamberPair && &order==&orders.back());
                    robot->SetGroupLogic(testGroup-int(second));
                    mergingCount+=second;
                }
                else robot->m_SceneHold=true;
            }
            if (merge && (mergingCount<=0 || mergingCount>=groupCount)) return 2;
            player->m_PlayerGroup[testGroup].m_RobotCnt=groupCount-mergingCount;
            const D3DXVECTOR2 heading(1,0);
            const auto surface=attackPortal ? EBridgeGoalSurface::Lower :
                (attackTunnel || attackChamber) ? EBridgeGoalSurface::Automatic : EBridgeGoalSurface::Upper;
            player->PGOrderMoveTo(testGroup,groupTarget,&heading,surface,
                attackMove ? EPlayerMoveMode::AttackMove : EPlayerMoveMode::Normal);
            if (merge || chamberPair) {
                const D3DXVECTOR2 reverseHeading(0,-1);
                player->m_PlayerGroup[testGroup-1].m_RobotCnt=mergingCount;
                player->PGOrderMoveTo(testGroup-1,groupTarget,&reverseHeading,surface,
                    chamberPair ? EPlayerMoveMode::AttackMove : EPlayerMoveMode::Normal);
            }
        } else if (!grouped) {
            for (const auto &order : orders) {
                if (order.tick==step && order.robot->m_Object && order.robot->m_Object->IsLiveRobot())
                    order.robot->m_Object->AsRobot()->MoveTo(order.x,order.y,
                        layeredSheltered ? EBridgeGoalSurface::Automatic : EBridgeGoalSurface::Upper,
                        sheltered ? EGroundRoutePreference::Sheltered : EGroundRoutePreference::Standard);
            }
        }
        LARGE_INTEGER before{},after{};
        if (timing) QueryPerformanceCounter(&before);
        form.Takt(10);
        if (timing) {
            QueryPerformanceCounter(&after);
            samples.push_back(after.QuadPart-before.QuadPart);
            if (measureLaunch) {
                const auto queue=scheduler.LastRouteQueueSample();
                if (queue.pending) searchSamples.push_back(queue.elapsed);
                queuePeak=max(queuePeak,queue.pending);
                searchWork+=queue.work;
            }
        }
        if (measureLaunch && step>=max(0,groupTick)) {
            for (auto &order : orders) {
                if (order.firstMotion>=0 || !order.robot->m_Object || !order.robot->m_Object->IsLiveRobot()) continue;
                const auto *robot=order.robot->m_Object->AsRobot();
                if (POW2(robot->m_PosX-order.initial.x)+POW2(robot->m_PosY-order.initial.y)>1.f)
                    order.firstMotion=(step+1-order.tick)*10;
            }
        }
        if (attackMove && step>=groupTick) {
            if (chamberPair && orders.front().robot->m_Object && orders.back().robot->m_Object &&
                orders.front().robot->m_Object->IsLiveRobot() && orders.back().robot->m_Object->IsLiveRobot()) {
                const auto &first=*orders.front().robot->m_Object->AsRobot();
                const auto &second=*orders.back().robot->m_Object->AsRobot();
                if (first.m_AttackMoveSlotLower && second.m_AttackMoveSlotLower) {
                    sharedPocket=true;
                    duplicatePocket|=first.m_AttackMoveSlot.Dist2(second.m_AttackMoveSlot)*POW2(GLOBAL_SCALE_MOVE)<
                        POW2(2*COLLIDE_BOT_R);
                }
            }
            bool firing=false, moving=false;
            for (auto &order : orders) {
                if (!order.robot->m_Object || !order.robot->m_Object->IsLiveRobot()) continue;
                const auto *robot=order.robot->m_Object->AsRobot();
                const bool advanced=(POW2(robot->m_PosX-order.initial.x)+POW2(robot->m_PosY-order.initial.y))>.01f;
                const bool detourActive=robot->m_AttackMoveSlot.x>=0 && (!attackChamber || robot->m_AttackMoveSlotLower);
                if (attackDetour && detourActive) order.detoured=true;
                else if (order.detoured) order.detourEnded=true;
                if (robot->m_AttackMoveSlotLower) {
                    if (attackTunnel || !robot->m_BridgeLower) return 1;
                    order.reachedPocket|=robot->m_AttackMoveSlotReached;
                }
                if (attackTunnel && robot->m_BridgeLower) order.enteredTunnel=true;
                else if (order.enteredTunnel) order.leftTunnel=true;
                if (attackChamber && detourActive && robot->m_AttackMoveSlotReached) {
                    int heat=0;
                    bool firingGun=false;
                    for (int weapon=0;weapon<robot->GetWeaponCount();++weapon) {
                        const auto &gun=robot->GetWeapon(weapon);
                        heat+=gun.m_Heat;
                        firingGun|=gun.ActiveDirectWeapon()!=nullptr;
                    }
                    if (firingGun && order.pocketHeat>=0 && heat>order.pocketHeat) order.detourFired=true;
                    order.pocketHeat=heat;
                } else order.pocketHeat=-1;
                const bool detourShot=attackDetour && !attackChamber && detourActive && !order.detourFired;
                const bool tunnelShot=attackTunnel && robot->m_BridgeLower && advanced && !order.firedInTunnel;
                if (robot->m_AttackMoveFiring && (detourShot || tunnelShot)) {
                    for (int weapon=0;weapon<robot->GetWeaponCount();++weapon) {
                        const auto &gun=robot->GetWeapon(weapon);
                        if (!gun.ActiveDirectWeapon() || gun.m_Heat<=0) continue;
                        order.detourFired|=detourShot;
                        order.firedInTunnel|=tunnelShot;
                        break;
                    }
                }
                if (robot->m_AttackMoveFiring) firing=true;
                else if (step>groupTick && advanced) moving=true;
                order.initial={robot->m_PosX,robot->m_PosY,0.f};
            }
            if (firing) {
                engaged=true;
                unengagedMoved=unengagedMoved || moving;
            } else if (engaged && moving) resumed=true;
        }
    }
    if (!samples.empty()) {
        std::sort(samples.begin(),samples.end());
        const auto p95=samples[(samples.size()-1)*95/100];
        fprintf(log.get(),"Battle tick p95: %.3f ms (%zu ticks).\n",1000.0*p95/frequency.QuadPart,samples.size());
    }

    int reached=0,expected=0,alreadyInPlace=0;
    std::vector<D3DXVECTOR3> assignedSlots;
    for (size_t i=0;i<orders.size();++i) {
        const auto &order=orders[i];
        bool superseded=false;
        for (size_t j=0;j<orders.size();++j)
            if (order.robot.get()==orders[j].robot.get() &&
                (order.tick<orders[j].tick || (order.tick==orders[j].tick && i<j))) superseded=true;
        if (superseded) continue;
        ++expected;
        const auto *obj=order.robot->m_Object;
        if (!obj || !obj->IsLiveRobot()) continue;
        auto *robot=order.robot->m_Object->AsRobot();
        constexpr int half=ROBOT_MOVECELLS_PER_SIZE/2;
        D3DXVECTOR3 target((order.x+half)*GLOBAL_SCALE_MOVE,(order.y+half)*GLOBAL_SCALE_MOVE,0.f);
        bool valid=true;
        if (deck) {
            const int floor=order.tick<0 ? order.floor : robot->m_SceneGoalFloor;
            target=order.tick<0 ? order.local : robot->m_SceneGoalLocal;
            valid=floor && floor==robot->m_SceneFloor && g_MatrixMap->SceneRobotGoalWorld(floor,target);
            if (valid && order.tick<0) {
                const D3DXVECTOR3 travel(robot->m_PosX-order.initial.x,robot->m_PosY-order.initial.y,
                    robot->NavigationFloorZ()-order.initial.z);
                valid=POW2(travel.x)+POW2(travel.y)+POW2(travel.z)>4.f;
                fprintf(log.get(),"Passenger travel: %.1f,%.1f,%.1f\n",travel.x,travel.y,travel.z);
            } else if (valid) {
                for (const auto &point : assignedSlots)
                    if (POW2(point.x-target.x)+POW2(point.y-target.y)<POW2(2*COLLIDE_BOT_R)) valid=false;
                assignedSlots.push_back(target);
            }
        } else if (ramp) {
            valid=robot->SceneMoveGoalReached(CPoint(order.x,order.y));
            target=robot->m_SceneGoalLocal;
            g_MatrixMap->SceneRobotGoalWorld(robot->m_SceneGoalFloor,target);
        } else if (attackMove || formation) {
            const auto *env=robot->GetEnv();
            const CPoint slot=env->m_Place>=0 ? g_MatrixMap->m_RN.GetPlace(env->m_Place)->m_Pos : env->m_PlaceAdd;
            target.x=float(slot.x+half)*GLOBAL_SCALE_MOVE;
            target.y=float(slot.y+half)*GLOBAL_SCALE_MOVE;
            valid=slot.x>=0 && slot.y>=0 && (!attackPortal || robot->m_BridgeLower);
            if (formation && valid) {
                for (const auto &point : assignedSlots)
                    if (POW2(point.x-target.x)+POW2(point.y-target.y)<POW2(2*COLLIDE_BOT_R)) valid=false;
                assignedSlots.push_back(target);
            }
        }
        const bool arrived=valid && POW2(robot->m_PosX-target.x)+POW2(robot->m_PosY-target.y)<=4.f;
        if (formation && arrived && order.firstMotion<0 &&
            POW2(order.initial.x-target.x)+POW2(order.initial.y-target.y)<=4.f) ++alreadyInPlace;
        if (!stress || !arrived)
            fprintf(log.get(),"Ground order %s end=%.1f,%.1f target=%.1f,%.1f\n",
                arrived ? "arrived" : "pending",robot->m_PosX,robot->m_PosY,target.x,target.y);
        if (arrived) ++reached;
    }
    fprintf(log.get(),"Ground orders: %d/%d arrived.\n",reached,expected);
    if (measureLaunch) {
        const auto queueRemaining=scheduler.PendingRouteCount();
        if (!searchSamples.empty()) {
            std::sort(searchSamples.begin(),searchSamples.end());
            const auto p95=searchSamples[(searchSamples.size()*95+99)/100-1];
            fprintf(log.get(),"Search queue: peak=%zu remaining=%zu work=%zu active_ticks=%zu p95_active=%.3f ms.\n",
                queuePeak,queueRemaining,searchWork,searchSamples.size(),1000.0*p95/frequency.QuadPart);
        }
        const int elapsed=g_MatrixMap->GetTime()-simStart;
        if (elapsed<ticks*10) {
            fprintf(log.get(),"Battle advanced only %d/%d ms.\n",elapsed,ticks*10);
            return 1;
        }
        std::vector<int> delays;
        for (const auto &order : orders)
            if (order.firstMotion>=0) delays.push_back(order.firstMotion);
        std::sort(delays.begin(),delays.end());
        if (!delays.empty())
            fprintf(log.get(),"First motion: %zu robots, p50=%d ms, p95=%d ms simulation time.\n",
                delays.size(),delays[(delays.size()-1)/2],delays[(delays.size()-1)*95/100]);
        if (alreadyInPlace) fprintf(log.get(),"Robots already in their assigned slots: %d.\n",alreadyInPlace);
        const int robotCount=stress ? stressRobots : formationRobots;
        if (expected!=robotCount || delays.size()+alreadyInPlace!=robotCount || queueRemaining) return 1;
    }
    if (attackMove && !attackTunnel && !attackChamber) {
        fprintf(log.get(),"Attack move: battle=%d other_robot_moved=%d resumed=%d\n",engaged,unengagedMoved,resumed);
        if (!engaged || !unengagedMoved || !resumed) return 1;
    }
    if (attackDetour) {
        const bool finished=std::any_of(orders.begin(),orders.end(),[attackChamber](const Order &order) {
            return order.detoured && order.detourFired && order.detourEnded && (!attackChamber || order.reachedPocket);
        });
        fprintf(log.get(),"Attack move detour: %d completed.\n",finished);
        if (!finished) return 1;
    }
    if (chamberPair) {
        const auto finished=std::count_if(orders.begin(),orders.end(),[](const Order &order) {
            return order.reachedPocket && order.detourFired && order.detourEnded;
        });
        fprintf(log.get(),"Underground groups: simultaneous=%d overlapping_slots=%d fired_and_resumed=%d/2\n",
            sharedPocket,duplicatePocket,int(finished));
        if (!sharedPocket || duplicatePocket || finished!=2) return 1;
    }
    if (attackTunnel) {
        bool firedOnMove=false;
        for (const auto &order : orders) {
            fprintf(log.get(),"Attack move tunnel: entered=%d fired_on_move=%d exited=%d\n",
                order.enteredTunnel,order.firedInTunnel,order.leftTunnel);
            if (!order.enteredTunnel || !order.leftTunnel) return 1;
            firedOnMove|=order.firedInTunnel;
        }
        if (!firedOnMove) return 1;
    }
    return reached==expected ? 0 : 1;
}

static int TestBaseExit(CFormMatrixGame &form,const wchar_t *report)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    const int player=g_MatrixMap->PlayerSideId();
    wchar_t delay[16];
    const DWORD delayLength=GetEnvironmentVariableW(L"PB_TEST_BASE_DELAY_MS",delay,_countof(delay));
    const int delayMs=delayLength && delayLength<_countof(delay) ? min(max(_wtoi(delay),0),40000) : 0;
    for (int time=0;time<=delayMs;time+=10) form.Takt(10);
    CMatrixBuilding *base=nullptr;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (obj->IsLiveBuilding() && obj->GetSide()==player && obj->AsBuilding()->IsBase()) {
            base=obj->AsBuilding();
            break;
        }
    }
    if (!base) return 2;

    SSpecialBot design{};
    design.m_Team=-1;
    design.m_Chassis.m_nKind=RUK_CHASSIS_TRACK;
    design.m_Chassis.m_nType=MRT_CHASSIS;
    design.m_Armor.m_Unit.m_nKind=RUK_ARMOR_PASSIVE;
    design.m_Armor.m_Unit.m_nType=MRT_ARMOR;
    design.m_Weapon[0].m_Unit.m_nKind=RUK_WEAPON_MACHINEGUN;
    design.m_Weapon[0].m_Unit.m_nType=MRT_WEAPON;
    if (!design.ApplyPartRestrictions()) return 2;

    const auto &matrix=base->GetMatrix();
    const D3DXVECTOR2 entrance(matrix._21,matrix._22);
    const D3DXVECTOR2 lateral(entrance.y,-entrance.x);
    const auto center=base->m_Pos;
    const bool moving=g_MatrixMap->SceneMovesBase(base);
    constexpr int half=ROBOT_MOVECELLS_PER_SIZE/2;
    const auto anchor=[half,moving](D3DXVECTOR2 point) {
        if (moving) return CPoint(Float2Int(point.x/GLOBAL_SCALE_MOVE)-half,Float2Int(point.y/GLOBAL_SCALE_MOVE)-half);
        int x=-1,y=-1;
        g_MatrixMap->PlaceGet(RUK_CHASSIS_TRACK-1,point.x-half*GLOBAL_SCALE_MOVE,
            point.y-half*GLOBAL_SCALE_MOVE,&x,&y);
        return CPoint(x,y);
    };
    const auto point=center+entrance*(BASE_DIST+GLOBAL_SCALE_MOVE);
    auto *blocker=design.GetRobot({point.x,point.y,g_MatrixMap->GetZ(point.x,point.y)},player);
    if (moving) blocker->m_SceneFloor=g_MatrixMap->SceneRobotFloorAt(point.x,point.y,base->m_BuildZ);
    blocker->m_SceneHold=true;
    g_MatrixMap->AddObject(blocker,true);
    blocker->JoinToGroup();
    blocker->CreateTextures();
    blocker->MapPosCalc();
    const auto goal=anchor(center+entrance*155.f-lateral*30.f);

    auto *queued=design.GetRobot({center.x,center.y,base->GetFloorZ()},player);
    queued->SetBase(base);
    base->m_BS.AddItem(queued);
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    std::unique_ptr<SObjectCore,decltype(releaseCore)> botCore(queued->GetCore(DEBUG_CALL_INFO),releaseCore);
    std::unique_ptr<SObjectCore,decltype(releaseCore)> blockerCore(blocker->GetCore(DEBUG_CALL_INFO),releaseCore);

    int waitingAt=-1,releasedAt=-1,exitedAt=-1;
    float maxStep=0.f,waitTravel=0.f;
    D3DXVECTOR2 waitPosition;
    const D3DXVECTOR2 target((goal.x+half)*GLOBAL_SCALE_MOVE,(goal.y+half)*GLOBAL_SCALE_MOVE);
    const auto arrived=[&](const CMatrixRobotAI &robot) {
        return moving ? robot.SceneMoveGoalReached(goal) : POW2(robot.m_PosX-target.x)+POW2(robot.m_PosY-target.y)<=4.f;
    };
    for (int step=0;step<3500 && !FLAG(g_Flags,GFLAG_EXITLOOP);++step) {
        auto *robot=botCore->m_Object ? botCore->m_Object->AsRobot() : nullptr;
        if (!robot || !blockerCore->m_Object) return 1;
        const D3DXVECTOR2 before(robot->m_PosX,robot->m_PosY);
        const auto relative=before-base->m_Pos;
        if (waitingAt<0 && robot->m_CurrState==ROBOT_BASE_MOVEOUT) {
            waitingAt=step;
            waitPosition=relative;
            robot->SetGroupLogic(-1);
            robot->MoveTo(goal.x,goal.y,EBridgeGoalSurface::Upper);
        }
        if (waitingAt>=0 && releasedAt<0) {
            const auto displacement=relative-waitPosition;
            waitTravel=max(waitTravel,D3DXVec2Length(&displacement));
            if (step>=waitingAt+180) {
                releasedAt=step;
                blocker->m_SceneHold=false;
                const auto clearGoal=anchor(base->m_Pos+entrance*170.f+lateral*80.f);
                blocker->MoveTo(clearGoal.x,clearGoal.y,EBridgeGoalSurface::Upper);
            }
        }
        form.Takt(10);
        if (!botCore->m_Object) return 1;
        if (waitingAt>=0) {
            const auto travel=D3DXVECTOR2(robot->m_PosX,robot->m_PosY)-before;
            maxStep=max(maxStep,D3DXVec2Length(&travel));
            if (exitedAt<0 && !robot->GetBase()) exitedAt=step;
            if (exitedAt>=0 && arrived(*robot)) break;
        }
    }
    const auto *robot=botCore->m_Object->AsRobot();
    const auto baseShift=base->m_Pos-center;
    const bool reached=arrived(*robot);
    fprintf(log.get(),"Base exit: wait_tick=%d release_tick=%d exit_tick=%d drift=%.2f max_step=%.2f base_travel=%.2f arrived=%d\n",
        waitingAt,releasedAt,exitedAt,waitTravel,maxStep,D3DXVec2Length(&baseShift),reached);
    return releasedAt>=0 && exitedAt>releasedAt && reached && waitTravel<2.f && maxStep<8.f &&
        (!moving || D3DXVec2LengthSq(&baseShift)>POW2(GLOBAL_SCALE_MOVE)) ? 0 : 1;
}

static int TestBaseCapture(CFormMatrixGame &form,const wchar_t *report,bool cancel)
{
    const std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    struct Restore { ~Restore() { g_MatrixMap->m_NavigationTestDirectOrders=false; } } restore;
    g_MatrixMap->m_NavigationTestDirectOrders=true;
    const int player=g_MatrixMap->PlayerSideId();
    CMatrixBuilding *base=nullptr;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (obj->IsLiveBuilding() && obj->AsBuilding()->IsBase() && obj->GetSide()>0 &&
            g_MatrixMap->AreBattleOpponents(player,obj->GetSide())) {
            base=obj->AsBuilding();
            break;
        }
    }
    if (!base) return 2;
    const int owner=base->GetSide(),chassis=RUK_CHASSIS_TRACK-1;
    const D3DXVECTOR2 nose(base->GetMatrix()._21,base->GetMatrix()._22);
    const D3DXVECTOR2 requested=base->m_Pos+nose*(BASE_DIST+55.f);
    constexpr int size=ROBOT_MOVECELLS_PER_SIZE,half=size/2;
    int sx=Float2Int(requested.x/GLOBAL_SCALE_MOVE)-half,sy=Float2Int(requested.y/GLOBAL_SCALE_MOVE)-half;
    if (!g_MatrixMap->PlaceFindNear(chassis,size,sx,sy,nullptr)) return 2;
    const float x=(sx+half)*GLOBAL_SCALE_MOVE,y=(sy+half)*GLOBAL_SCALE_MOVE;
    SSpecialBot design{};
    design.m_Team=-1;
    design.m_Chassis.m_nKind=RUK_CHASSIS_TRACK;
    design.m_Chassis.m_nType=MRT_CHASSIS;
    design.m_Armor.m_Unit.m_nKind=RUK_ARMOR_PASSIVE;
    design.m_Armor.m_Unit.m_nType=MRT_ARMOR;
    if (!design.ApplyPartRestrictions()) return 2;
    auto *robot=design.GetRobot({x,y,g_MatrixMap->GetZ(x,y)},player);
    g_MatrixMap->AddObject(robot,true);
    robot->JoinToGroup();
    robot->CreateTextures();
    robot->MapPosCalc();
    robot->SetGroupLogic(-1);
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    const std::unique_ptr<SObjectCore,decltype(releaseCore)> robotCore(robot->GetCore(DEBUG_CALL_INFO),releaseCore);
    robot->CaptureFactory(base);

    bool entered=false,cancelled=false,departed=false;
    float maxStep=0.f;
    for (int tick=0;tick<4500 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        if (!robotCore->m_Object || base->GetSide()==player) break;
        const D3DXVECTOR2 before(robot->m_PosX,robot->m_PosY);
        const auto relative=before-base->m_Pos;
        const float depth=D3DXVec2Dot(&relative,&nose);
        entered|=robot->GetBase()==base && depth<BASE_DIST-12.f;
        if (cancel && entered && !cancelled && !robot->IsCommittedToBaseCapture()) {
            robot->BreakAllOrders();
            cancelled=!robot->FindOrderLikeThat(ROT_CAPTURE_FACTORY);
        }
        form.Takt(10);
        if (!robotCore->m_Object) break;
        const D3DXVECTOR2 step(robot->m_PosX-before.x,robot->m_PosY-before.y);
        maxStep=max(maxStep,D3DXVec2Length(&step));
        if (cancelled && !robot->GetBase() && robot->m_CurrState==ROBOT_SUCCESSFULLY_BUILD &&
            !robot->IsDisableManual() && POW2(robot->m_PosX-base->m_Pos.x)+POW2(robot->m_PosY-base->m_Pos.y)>=POW2(BASE_DIST)) {
            departed=true;
            break;
        }
    }
    fprintf(log.get(),"Base capture: entered=%d cancelled=%d departed=%d captured=%d alive=%d max_step=%.2f\n",
        entered,cancelled,departed,base->GetSide()==player,robotCore->m_Object!=nullptr,maxStep);
    return entered && maxStep<8.f && (cancel ? cancelled && departed && base->GetSide()==owner :
        base->GetSide()==player && !robotCore->m_Object) ? 0 : 1;
}

static int TestTacticalAttack(CFormMatrixGame &form,const wchar_t *report,bool fog,bool flank,bool fan)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    form.Takt(10);
    const auto releaseCore=[](SObjectCore *core) { core->Release(); };
    using Core=std::unique_ptr<SObjectCore,decltype(releaseCore)>;
    std::vector<Core> attackers;
    Core enemy(nullptr,releaseCore);
    auto *side=g_MatrixMap->GetPlayerSide();
    constexpr int group=MAX_LOGIC_GROUP-1;
    int blocked=0;
    SObjectCore *coverCore=nullptr;
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (!obj->IsLiveRobot()) continue;
        auto *robot=obj->AsRobot();
        if (obj->GetSide()==side->m_Id && (robot->m_PosX<400.f ||
            (flank && POW2(robot->m_PosX-565.f)+POW2(robot->m_PosY-630.f)<25.f))) {
            robot->SetGroupLogic(fan ? group-int(attackers.size()) : group);
            attackers.emplace_back(obj->GetCore(DEBUG_CALL_INFO),releaseCore);
            if (robot->m_PosX>=400.f) coverCore=attackers.back().get();
        } else if (g_MatrixMap->AreBattleOpponents(side->m_Id,obj->GetSide()) &&
                   POW2(robot->m_PosX-520.f)+POW2(robot->m_PosY-580.f)<POW2(25.f)) {
            enemy.reset(obj->GetCore(DEBUG_CALL_INFO));
        }
    }
    if (attackers.size()!=(flank ? 3u : 2u) || !enemy || (flank && !coverCore)) {
        fprintf(log.get(),"Tactical setup failed: attackers=%zu target=%d\n",attackers.size(),bool(enemy));
        return 2;
    }
    auto *target=enemy->m_Object->AsRobot();
    const float hp=target->GetHitPoint();
    std::vector<D3DXVECTOR2> start;
    for (const auto &core : attackers) {
        const auto *robot=core->m_Object->AsRobot();
        start.emplace_back(robot->m_PosX,robot->m_PosY);
        const auto from=D3DXVECTOR3(robot->m_PosX,robot->m_PosY,robot->NavigationFloorZ()+20.f);
        const auto aim=D3DXVECTOR3(target->m_PosX,target->m_PosY,target->NavigationFloorZ()+20.f);
        if (g_MatrixMap->Trace(nullptr,from,aim,TRACE_LANDSCAPE)==TRACE_STOP_LANDSCAPE) ++blocked;
    }
    const CPoint goal(target->GetMapPosX(),target->GetMapPosY());
    side->m_PlayerGroup[group].m_RobotCnt=fan ? 1 : int(attackers.size());
    side->PGOrderAttack(group,goal,target);
    if (fan) {
        side->m_PlayerGroup[group-1].m_RobotCnt=1;
        side->PGOrderAttack(group-1,goal,target);
    }

    const bool visibleAtStart=g_MatrixMap->PlayerCanSee(target);
    CPoint remembered(-1,-1);
    int hiddenTicks=0;
    bool followedHidden=false,reacquired=false;
    float damage=0.f;
    int separated=0;
    bool distinctSlots=false;
    std::array<bool,2> fired{};
    float spread=0.f;
    int flankRobot=-1;
    CPoint flankGoal(-1,-1);
    bool flankReached=false;
    float coverTravel=0.f;
    const auto *initialCover=coverCore ? coverCore->m_Object->AsRobot() : nullptr;
    const D3DXVECTOR2 coverStart(initialCover ? initialCover->m_PosX : 0.f,initialCover ? initialCover->m_PosY : 0.f);
    for (int tick=0;tick<2800 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        form.Takt(10);
        if (!enemy->m_Object || !enemy->m_Object->IsLiveRobot()) { damage=hp; break; }
        damage=hp-enemy->m_Object->AsRobot()->GetHitPoint();
        auto *a=attackers[0]->m_Object;
        auto *b=attackers[1]->m_Object;
        if (!a || !b || !a->IsLiveRobot() || !b->IsLiveRobot()) break;
        const auto *one=a->AsRobot();
        const auto *two=b->AsRobot();
        if (POW2(one->m_PosX-two->m_PosX)+POW2(one->m_PosY-two->m_PosY)>POW2(2*COLLIDE_BOT_R)) ++separated;
        const auto *slotOne=GetPlacePtr(a->AsRobot()->GetEnv()->m_Place);
        const auto *slotTwo=GetPlacePtr(b->AsRobot()->GetEnv()->m_Place);
        if (slotOne && slotTwo && slotOne->m_Pos.Dist2(slotTwo->m_Pos)>=POW2(ROBOT_MOVECELLS_PER_SIZE))
            distinctSlots=true;
        if (fan) {
            const CMatrixRobotAI *pair[]={one,two};
            for (size_t i=0;i<fired.size();++i)
                for (int weapon=0;!fired[i] && weapon<pair[i]->GetWeaponCount();++weapon) {
                    const auto &gun=pair[i]->GetWeapon(weapon);
                    fired[i]=gun.ActiveDirectWeapon() && gun.m_Heat>0;
                }
            if (fired[0] && fired[1]) {
                const auto *focus=enemy->m_Object->AsRobot();
                const D3DXVECTOR2 first(one->m_PosX-focus->m_PosX,one->m_PosY-focus->m_PosY);
                const D3DXVECTOR2 second(two->m_PosX-focus->m_PosX,two->m_PosY-focus->m_PosY);
                const float length=D3DXVec2Length(&first)*D3DXVec2Length(&second);
                if (length>0.f)
                    spread=max(spread,acosf(max(-1.f,min(1.f,D3DXVec2Dot(&first,&second)/length)))*ToGrad);
            }
        }
        if (flank) {
            if (!coverCore->m_Object || !coverCore->m_Object->IsLiveRobot()) return 1;
            const auto *cover=coverCore->m_Object->AsRobot();
            if (flankRobot<0) {
                for (size_t i=0;i<attackers.size();++i) {
                    auto *actor=attackers[i]->m_Object;
                    if (!actor || !actor->IsLiveRobot()) continue;
                    auto *unit=actor->AsRobot();
                    if (unit->m_FlankUntil && unit->GetMoveToCoords(flankGoal)) flankRobot=int(i);
                }
            }
            if (flankRobot>=0 && attackers[flankRobot]->m_Object) {
                auto *unit=attackers[flankRobot]->m_Object->AsRobot();
                constexpr int half=ROBOT_MOVECELLS_PER_SIZE/2;
                flankReached=flankReached || (POW2(unit->m_PosX-(flankGoal.x+half)*GLOBAL_SCALE_MOVE)+
                    POW2(unit->m_PosY-(flankGoal.y+half)*GLOBAL_SCALE_MOVE)<=4.f);
            }
            const auto displacement=D3DXVECTOR2(cover->m_PosX,cover->m_PosY)-coverStart;
            coverTravel=max(coverTravel,D3DXVec2Length(&displacement));
        }
        if (fog) {
            const auto &order=side->m_PlayerGroup[group];
            const bool targeting=a->AsRobot()->GetEnv()->m_TargetAttack==enemy->m_Object ||
                                 b->AsRobot()->GetEnv()->m_TargetAttack==enemy->m_Object;
            if (!g_MatrixMap->PlayerCanSee(enemy->m_Object)) {
                ++hiddenTicks;
                if (hiddenTicks==1) remembered=order.m_To;
                if (hiddenTicks>20 && (!(remembered==order.m_To) || targeting)) followedHidden=true;
            } else if (hiddenTicks>=100 && targeting && order.m_Obj==enemy->m_Object) {
                reacquired=true;
                break;
            }
        } else if (fan && damage>=2.f && distinctSlots && spread>=45.f) break;
        else if (!fan && !flank && damage>=2.f && separated>=50) break;
        else if (flank && flankReached && damage>=2.f) break;
    }
    float moved=0.f;
    for (size_t i=0;i<attackers.size();++i) {
        auto *actor=attackers[i]->m_Object;
        if (!actor || !actor->IsLiveRobot()) continue;
        const auto *robot=actor->AsRobot();
        const auto delta=D3DXVECTOR2(robot->m_PosX,robot->m_PosY)-start[i];
        moved=max(moved,D3DXVec2Length(&delta));
    }
    fprintf(log.get(),"Tactical attack: blocked=%d damage=%.1f moved=%.1f distinct_slots=%d separated_ticks=%d\n",
        blocked,damage,moved,distinctSlots,separated);
    if (fog) {
        fprintf(log.get(),"Fog pursuit: initially_visible=%d hidden_ticks=%d followed_hidden=%d reacquired=%d\n",
            visibleAtStart,hiddenTicks,followedHidden,reacquired);
        if (enemy->m_Object) {
            const auto *actor=enemy->m_Object->AsRobot();
            const auto center=actor->GetGeoCenter();
            fprintf(log.get(),"Fog target: robot=%.1f,%.1f bounds=%.1f,%.1f visible=%d\n",
                actor->m_PosX,actor->m_PosY,center.x,center.y,g_MatrixMap->PlayerCanSee(actor));
        }
        return visibleAtStart && hiddenTicks>=100 && !followedHidden && reacquired ? 0 : 1;
    }
    if (flank) {
        fprintf(log.get(),"Group flank: assigned=%d reached=%d cover_travel=%.1f\n",flankRobot>=0,flankReached,coverTravel);
        return flankReached && blocked==2 && damage>=2.f && moved>=20.f && coverTravel<6.f ? 0 : 1;
    }
    if (fan) {
        fprintf(log.get(),"Shared target: groups=2 fired=%d,%d spread_deg=%.1f\n",fired[0],fired[1],spread);
        return distinctSlots && damage>=2.f && spread>=45.f ? 0 : 1;
    }
    return blocked==int(attackers.size()) && damage>=2.f && moved>=20.f && distinctSlots && separated>=50 ? 0 : 1;
}

static int TestTacticalFire(CFormMatrixGame &form,const wchar_t *report,bool artillery)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    form.Takt(10);
    using ReleaseCore=void (*)(SObjectCore *);
    const ReleaseCore releaseCore=[](SObjectCore *core) { core->Release(); };
    using Ref=std::unique_ptr<SObjectCore,ReleaseCore>;
    std::vector<Ref> attackers,targets;
    auto *side=g_MatrixMap->GetPlayerSide();
    for (auto *obj=CMatrixMapStatic::GetFirstLogic();obj;obj=obj->GetNextLogic()) {
        if (!obj->IsLiveRobot()) continue;
        auto &list=obj->GetSide()==side->m_Id ? attackers : targets;
        list.emplace_back(obj->GetCore(DEBUG_CALL_INFO),releaseCore);
    }
    const size_t count=artillery ? 1 : 2;
    if (attackers.size()!=count || targets.size()!=count) return 2;
    std::sort(targets.begin(),targets.end(),[](const Ref &a,const Ref &b) {
        return a->m_Object->AsRobot()->m_PosX<b->m_Object->AsRobot()->m_PosX;
    });
    auto *primary=targets[0]->m_Object->AsRobot();
    for (const auto &target : targets) target->m_Object->AsRobot()->m_SceneHold=true;
    if (!artillery) primary->InitMaxHitpoint(1.f);
    const float hp=primary->GetHitPoint();
    bool straightBlocked=false,arcClear=false;
    const auto *initial=attackers[0]->m_Object->AsRobot();
    const D3DXVECTOR2 initialPosition(initial->m_PosX,initial->m_PosY);
    if (artillery) {
        const D3DXVECTOR3 muzzle(initial->m_PosX,initial->m_PosY,initial->NavigationFloorZ()+20.f);
        const D3DXVECTOR3 aim(primary->m_PosX,primary->m_PosY,primary->NavigationFloorZ()+20.f);
        straightBlocked=g_MatrixMap->Trace(nullptr,muzzle,aim,TRACE_LANDSCAPE)==TRACE_STOP_LANDSCAPE;
        arcClear=CMatrixEffectWeapon::CanGroundMortarReach(muzzle,aim,attackers[0]->m_Object,primary);
    }
    for (size_t i=0;i<attackers.size();++i) {
        auto *robot=attackers[i]->m_Object->AsRobot();
        const int group=MAX_LOGIC_GROUP-1-int(i);
        robot->SetGroupLogic(group);
        for (const auto &target : targets)
            if (!robot->GetEnv()->SearchEnemy(target->m_Object)) robot->GetEnv()->AddToList(target->m_Object);
        side->m_PlayerGroup[group].m_RobotCnt=1;
    }
    for (size_t i=0;i<attackers.size();++i) {
        const int group=MAX_LOGIC_GROUP-1-int(i);
        if (artillery) side->PGOrderAttack(group,CPoint(primary->GetMapPosX(),primary->GetMapPosY()),primary);
        else side->PGOrderStop(group);
    }
    bool split=false;
    float damage=0,travel=0;
    for (int tick=0;tick<(artillery ? 1600 : 240);++tick) {
        form.Takt(10);
        if (!attackers[0]->m_Object || !attackers[0]->m_Object->IsLiveRobot()) break;
        if (artillery) {
            const auto *mortar=attackers[0]->m_Object->AsRobot();
            const auto delta=D3DXVECTOR2(mortar->m_PosX,mortar->m_PosY)-initialPosition;
            travel=(std::max)(travel,D3DXVec2Length(&delta));
            damage=targets[0]->m_Object && targets[0]->m_Object->IsLiveRobot() ?
                hp-targets[0]->m_Object->AsRobot()->GetHitPoint() : hp;
            if (damage>0.f) break;
        } else if (attackers[1]->m_Object && attackers[1]->m_Object->IsLiveRobot() &&
                   targets[0]->m_Object && targets[1]->m_Object) {
            auto *a=attackers[0]->m_Object->AsRobot()->GetEnv()->m_TargetAttack;
            auto *b=attackers[1]->m_Object->AsRobot()->GetEnv()->m_TargetAttack;
            split=a && b && a!=b;
            if (split) break;
        }
    }
    if (artillery) {
        fprintf(log.get(),"Artillery: direct_blocked=%d arc_clear=%d damage=%.1f travel=%.1f\n",
            straightBlocked,arcClear,damage,travel);
        return straightBlocked && arcClear && damage>0.f && travel<12.f ? 0 : 1;
    }
    fprintf(log.get(),"Fire allocation: distinct_targets_before_first_kill=%d\n",split);
    return split ? 0 : 1;
}

static int TestTacticalRepair(CFormMatrixGame &form, const wchar_t *report)
{
    std::unique_ptr<FILE, decltype(&fclose)> log(_wfopen(report, L"a"), &fclose);
    if (!log) return 2;
    RESETFLAG(g_MatrixMap->m_Flags, MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags, MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    form.Takt(10);
    const auto releaseCore = [](SObjectCore *core) { core->Release(); };
    using Ref = std::unique_ptr<SObjectCore, decltype(releaseCore)>;
    Ref medic(nullptr, releaseCore), patient(nullptr, releaseCore), enemy(nullptr, releaseCore);
    std::vector<Ref> attackers;
    auto *side = g_MatrixMap->GetPlayerSide();
    for (auto *obj = CMatrixMapStatic::GetFirstLogic(); obj; obj = obj->GetNextLogic()) {
        if (!obj->IsLiveRobot()) continue;
        auto *robot = obj->AsRobot();
        if (obj->GetSide() != side->m_Id) enemy.reset(obj->GetCore(DEBUG_CALL_INFO));
        else if (robot->GetRepairDist() > 0) medic.reset(obj->GetCore(DEBUG_CALL_INFO));
        else if (robot->m_PosX > 450.f) patient.reset(obj->GetCore(DEBUG_CALL_INFO));
        else attackers.emplace_back(obj->GetCore(DEBUG_CALL_INFO), releaseCore);
    }
    if (!medic || !patient || !enemy || attackers.size() != 2) {
        fprintf(log.get(), "Repair setup: medic=%d patient=%d target=%d attackers=%zu\n",
            bool(medic), bool(patient), bool(enemy), attackers.size());
        return 2;
    }
    auto *healer = medic->m_Object->AsRobot();
    auto *ally = patient->m_Object->AsRobot();
    auto *target = enemy->m_Object->AsRobot();
    constexpr int repairGroup = MAX_LOGIC_GROUP - 1;
    healer->SetGroupLogic(repairGroup);
    side->m_PlayerGroup[repairGroup].m_RobotCnt = 1;
    ally->m_SceneHold = true;
    ally->Damage(WEAPON_GUN, ally->GetGeoCenter(), D3DXVECTOR3(1.f, 0.f, 0.f), target->GetSide(), target);
    const float damagedHP = ally->GetHitPoint();
    const float targetHP = target->GetHitPoint();
    const D3DXVECTOR2 initial(healer->m_PosX, healer->m_PosY);
    const auto blocked = [&] {
        for (int i = 0; i < healer->GetWeaponCount(); ++i) {
            const auto &weapon = healer->GetWeapon(i);
            if (!weapon.IsEffectPresent() || weapon.GetWeaponType() != WEAPON_REPAIR) continue;
            D3DXVECTOR3 muzzle;
            weapon.GetWeaponPos(muzzle);
            return !RepairBeamClear(muzzle, *ally, healer);
        }
        return false;
    };
    const bool blockedAtStart = blocked();
    side->PGOrderRepair(repairGroup, ally);
    for (int i = 0; i < int(attackers.size()); ++i) {
        const int group = repairGroup - i - 1;
        attackers[i]->m_Object->AsRobot()->SetGroupLogic(group);
        side->m_PlayerGroup[group].m_RobotCnt = 1;
        side->PGOrderAttack(group, CPoint(target->GetMapPosX(), target->GetMapPosY()), target);
    }
    float healing = 0, healingWhileBlocked = 0, damage = 0, travel = 0;
    std::array<bool, 2> fired{};
    bool distinctSlots = false;
    for (int tick = 0; tick < 3200 && !FLAG(g_Flags, GFLAG_EXITLOOP); ++tick) {
        form.Takt(10);
        if (!medic->m_Object || !medic->m_Object->IsLiveRobot() ||
            !patient->m_Object || !patient->m_Object->IsLiveRobot()) break;
        const D3DXVECTOR2 delta = D3DXVECTOR2(healer->m_PosX, healer->m_PosY) - initial;
        travel = (std::max)(travel, D3DXVec2Length(&delta));
        const float gain = ally->GetHitPoint() - damagedHP;
        if (gain > healing && blocked()) healingWhileBlocked += gain - healing;
        healing = (std::max)(healing, gain);
        damage = enemy->m_Object && enemy->m_Object->IsLiveRobot() ?
            targetHP - enemy->m_Object->AsRobot()->GetHitPoint() : targetHP;
        std::array<CPoint, 2> slots{};
        bool bothAssigned = true;
        for (size_t i = 0; i < attackers.size(); ++i) {
            auto *obj = attackers[i]->m_Object;
            if (!obj || !obj->IsLiveRobot()) {
                bothAssigned = false;
                continue;
            }
            auto *robot = obj->AsRobot();
            if (!robot->GetMoveToCoords(slots[i])) bothAssigned = false;
            for (int gun = 0; gun < robot->GetWeaponCount(); ++gun)
                fired[i] |= robot->GetWeapon(gun).ActiveDirectWeapon() && robot->GetWeapon(gun).m_Heat > 0;
        }
        distinctSlots |= bothAssigned && slots[0].Dist2(slots[1]) >= POW2(ROBOT_MOVECELLS_PER_SIZE);
        if (healing >= 2.f && damage >= 2.f && fired[0] && fired[1] && distinctSlots) break;
    }
    fprintf(log.get(), "Tactical repair: blocked_at_start=%d blocked_healing=%.1f healed=%.1f travel=%.1f "
        "target_damage=%.1f distinct_slots=%d fired=%d/%d\n",
        blockedAtStart, healingWhileBlocked, healing, travel, damage, distinctSlots, fired[0], fired[1]);
    return blockedAtStart && healingWhileBlocked == 0.f && healing >= 2.f && travel >= 20.f &&
        damage >= 2.f && fired[0] && fired[1] && distinctSlots ? 0 : 1;
}

static int TestFactionCaptureFallback(CFormMatrixGame &form,const wchar_t *report)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    CMatrixBuilding *base=nullptr,*factory=nullptr;
    CMatrixRobotAI *capturer=nullptr;
    for (auto *object=CMatrixMapStatic::GetFirstLogic();object;object=object->GetNextLogic()) {
        if (object->IsLiveRobot() && object->GetSide()==2) capturer=object->AsRobot();
        if (!object->IsLiveBuilding() || object->GetSide()!=0) continue;
        if (object->IsBase()) base=object->AsBuilding();
        else factory=object->AsBuilding();
    }
    if (!base || !factory || !capturer || g_MatrixMap->PlayerSideId()==2) return 2;
    const auto retain=[](CMatrixMapStatic *object) {
        return std::unique_ptr<SObjectCore,void (*)(SObjectCore *)>(object->GetCore(DEBUG_CALL_INFO),
            [](SObjectCore *core) { core->Release(); });
    };
    const auto baseCore=retain(base), factoryCore=retain(factory), robotCore=retain(capturer);
    RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    capturer->CaptureFactory(base);
    bool deferred=false;
    const int started=g_MatrixMap->GetTime();
    for (int tick=0;tick<2000 && !FLAG(g_Flags,GFLAG_EXITLOOP);++tick) {
        form.Takt(10);
        if (!baseCore->m_Object || !factoryCore->m_Object || !robotCore->m_Object) return 1;
        deferred=deferred || (capturer->CanStartCapture(*factory) && !capturer->CanStartCapture(*base));
        if (factory->GetSide()==2) break;
    }
    fprintf(log.get(),"Faction capture fallback: deferred=%d base_owner=%d factory_owner=%d sim_ms=%d\n",
        int(deferred),base->GetSide(),factory->GetSide(),g_MatrixMap->GetTime()-started);
    return deferred && base->GetSide()==0 && factory->GetSide()==2 ? 0 : 1;
}

static int TestObserver(CFormMatrixGame &form, const wchar_t *report)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    auto &map = *g_MatrixMap;
    auto *side = map.GetPlayerSide();
    fprintf(log.get(),"Observer: faction=%d color=%06lX minimap=%06lX defaults=%d\n",
        side->m_Id, side->m_Color, side->m_ColorMM, int(g_Config.m_FactionStrategies));
    for (int i = 0; i < map.m_SideCnt; ++i)
        fprintf(log.get(),"Observer: strategy %d=%d\n",map.m_Side[i].m_Id,int(map.m_Side[i].m_BattleStrategy));

    CMatrixMapStatic *hidden = nullptr;
    for (auto *obj = CMatrixMapStatic::GetFirstLogic(); obj; obj = obj->GetNextLogic()) {
        if (obj->IsLiveRobot() && !map.PlayerFactionCanSee(obj)) {
            hidden = obj;
            break;
        }
    }
    if (!hidden) {
        fputs("Observer: fixture requires a hidden enemy robot.\n",log.get());
        return 2;
    }
    const auto position = hidden->GetGeoCenter();
    const auto typeObserve = [&form]() {
        for (int key : { KEY_O, KEY_B, KEY_S, KEY_E, KEY_R, KEY_V, KEY_E }) {
            form.Keyboard(true,key);
            form.Keyboard(false,key);
        }
    };

    const BYTE opacity = map.WarFogOpacity(position.x,position.y);
    typeObserve();
    const bool observes = map.m_ObserverMode && FLAG(map.m_Flags,MMFLAG_AUTOMATIC_MODE) &&
        map.GetPlayerSide() == side && map.PlayerCanSee(hidden) && !map.PlayerFactionCanSee(hidden) &&
        map.WarFogOpacity(position.x,position.y) == 0;
    typeObserve();
    const bool restored = !map.m_ObserverMode && !FLAG(map.m_Flags,MMFLAG_AUTOMATIC_MODE) &&
        !map.PlayerCanSee(hidden) && map.WarFogOpacity(position.x,position.y) == opacity;
    fprintf(log.get(),"Observer: enters=%d restores=%d fogOpacity=%u\n",int(observes),int(restored),unsigned(opacity));
    return observes && restored && opacity > 0 ? 0 : 1;
}

static int TestControlAuthority(CFormMatrixGame &form, const wchar_t *report)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    auto *side = g_MatrixMap->GetPlayerSide();
    using Ref = std::unique_ptr<SObjectCore, void(*)(SObjectCore *)>;
    std::vector<Ref> roster;
    for (auto *obj = CMatrixMapStatic::GetFirstLogic(); obj; obj = obj->GetNextLogic())
        if (obj->IsLiveRobot() && obj->GetSide() == side->m_Id && !obj->AsRobot()->IsDisableManual())
            roster.emplace_back(obj->GetCore(DEBUG_CALL_INFO), [](SObjectCore *core) { core->Release(); });
    if (roster.size() < 2) {
        fprintf(log.get(),"Control: available robots=%zu\n",roster.size());
        return 2;
    }
    const auto actor = [&](size_t i) -> CMatrixRobotAI * {
        auto *object = roster[i]->m_Object;
        return object && object->IsLiveRobot() ? object->AsRobot() : nullptr;
    };
    auto *manual = actor(0);
    auto *script = actor(1);
    int x=script->GetMapPosX()+16, y=script->GetMapPosY();
    if (!g_MatrixMap->PlaceFindNear(int(script->m_Unit[0].m_Kind)-1, ROBOT_MOVECELLS_PER_SIZE, x, y, script)) return 2;
    const CPoint goal(x,y);

    side->SetAutomaticMode(true);
    const bool started = script->MoveByScript(goal.x,goal.y);
    side->SetArcadedObject(script);
    const bool denied = !side->GetArcadedObject();
    side->SetArcadedObject(manual);
    const auto start = D3DXVECTOR2(manual->m_PosX,manual->m_PosY);
    float drift = 0.f;
    bool held = started;
    for (int tick = 0; tick < 40; ++tick) {
        form.Takt(10);
        if (!actor(0) || !actor(1)) return 1;
        CPoint actual(-1,-1);
        held &= script->IsScriptControlled() && script->GetGroupLogic() < 0 &&
            script->GetMoveToCoords(actual) && actual == goal;
        drift = max(drift,sqrtf(POW2(manual->m_PosX-start.x)+POW2(manual->m_PosY-start.y)));
    }
    const bool piloted = side->GetArcadedObject() == manual && manual->GetGroupLogic() < 0 && drift < 2.f;
    script->HoldByScript(true);
    side->SetArcadedObject(nullptr);
    side->CreateGroupFromCurrent(manual);
    const int group = side->SelGroupToLogicGroup();
    x=manual->GetMapPosX()+16;
    y=manual->GetMapPosY();
    if (!g_MatrixMap->PlaceFindNear(int(manual->m_Unit[0].m_Kind)-1, ROBOT_MOVECELLS_PER_SIZE, x, y, manual)) return 2;
    CPoint teamGoal(x,y);
    side->PGOrderMoveTo(group,teamGoal);
    const bool playerOrder = !FLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE) &&
        manual->GetGroupLogic() == group && manual->FindOrderLikeThat(ROT_MOVE_TO);
    const auto park = D3DXVECTOR2(script->m_PosX,script->m_PosY);
    bool parked = true;
    for (int tick = 0; tick < 60; ++tick) {
        form.Takt(10);
        if (!actor(0) || !actor(1)) return 1;
        parked &= script->IsScriptControlled() && script->GetGroupLogic() < 0 &&
            POW2(script->m_PosX-park.x)+POW2(script->m_PosY-park.y)<4.f;
    }
    script->HoldByScript(false);
    side->SetAutomaticMode(true);
    for (int tick = 0; tick < 60; ++tick) form.Takt(10);
    const bool released = actor(1) && !script->IsScriptControlled() && script->GetGroupLogic() >= 0;
    fprintf(log.get(),"Control: script_issued=%d manual_denied=%d scripted_route_preserved=%d direct=%d drift=%.2f group=%d held=%d resumed_auto=%d\n",
        int(started),int(denied),int(held),int(piloted),drift,int(playerOrder),int(parked),int(released));
    return started && denied && held && piloted && playerOrder && parked && released ? 0 : 1;
}

static int TestFullFactionBattle(CFormMatrixGame &form,const wchar_t *report,unsigned seed)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    auto &map=*g_MatrixMap;
    struct BuildingState {
        std::shared_ptr<SObjectCore> core;
        int owner;
    };
    std::vector<BuildingState> buildings;
    for (auto *object=CMatrixMapStatic::GetFirstLogic();object;object=object->GetNextLogic()) {
        if (object->IsLiveBuilding()) buildings.push_back({{object->GetCore(DEBUG_CALL_INFO),
            [](SObjectCore *core) { core->Release(); }},object->GetSide()});
    }
    SETFLAG(map.m_Flags,MMFLAG_AUTOMATIC_MODE|MMFLAG_FULLAUTO);
    const int started=map.GetTime();
    const ULONGLONG wallStart=GetTickCount64();
    bool valid=true;
    fprintf(log.get(),"Full faction battle: seed=%u scripted_victory=%d\n",seed,int(map.BattleScriptControlsVictory()));
    const auto sample=[&](int elapsed) {
        std::array<int,MAX_BATTLE_SIDES+1> robots{},waiting{};
        for (auto *object=CMatrixMapStatic::GetFirstLogic();object;object=object->GetNextLogic()) {
            const int side=object->GetSide();
            if (side<=0 || side>MAX_BATTLE_SIDES || !object->IsLiveRobot()) continue;
            ++robots[side];
            waiting[side]+=object->AsRobot()->GroundRouteStalled();
        }
        for (size_t i=0;i<buildings.size();++i) {
            auto &state=buildings[i];
            auto *object=state.core->m_Object;
            const int owner=object && object->IsLiveBuilding() ? object->GetSide() : -1;
            if (owner==state.owner) continue;
            fprintf(log.get(),"Full battle control: sim_ms=%d building=%zu previous=%d owner=%d\n",elapsed,i,state.owner,owner);
            state.owner=owner;
        }
        for (int i=0;i<map.m_SideCnt;++i) {
            auto &side=map.m_Side[i];
            if (side.m_Id<=0) continue;
            for (int resource=0;resource<g_Config.m_ResourceCount;++resource)
                valid=valid && side.GetResourcesAmount(ERes(resource))>=0;
            fprintf(log.get(),"Full battle side: sim_ms=%d side=%d status=%d robots=%d stalled=%d built=%d turrets=%d killed=%d",
                elapsed,side.m_Id,int(side.GetStatus()),robots[side.m_Id],waiting[side.m_Id],
                side.GetStatValue(STAT_ROBOT_BUILD),side.GetStatValue(STAT_TURRET_BUILD),side.GetStatValue(STAT_ROBOT_KILL));
            for (int n=0;n<side.m_TeamCnt;++n) {
                const auto &action=side.GetTeam(n)->m_Action;
                if (action.m_Type!=mlat_None) fprintf(log.get()," task=%d,%d,%d",n,int(action.m_Type),action.m_Region);
            }
            fputc('\n',log.get());
        }
        fflush(log.get());
    };
    fprintf(log.get(),"Battle difficulty: ai_level=%d improved_ai=%d enemy_damage=%.2f maintenance=%.2f friendly_fire=%.2f\n",
        map.m_Difficulty.aiLevel,int(g_Config.m_ImprovedAI),map.m_Difficulty.k_damage_enemy_to_player,
        map.m_Difficulty.k_time_before_maintenance,map.m_Difficulty.k_friendly_fire);
    sample(0);
    int timeLimit=600000;
    wchar_t duration[16]{};
    const DWORD size=GetEnvironmentVariableW(L"PB_TEST_BATTLE_MS",duration,_countof(duration));
    if (size>0 && size<_countof(duration)) {
        wchar_t *end=nullptr;
        const long requested=wcstol(duration,&end,10);
        if (!*end && requested>=1000 && requested<=timeLimit) timeLimit=int(requested);
    }
    int renderInterval=0;
    const DWORD renderSize=GetEnvironmentVariableW(L"PB_TEST_DRAW_EVERY_MS",duration,_countof(duration));
    if (renderSize>0 && renderSize<_countof(duration)) {
        wchar_t *end=nullptr;
        const long requested=wcstol(duration,&end,10);
        if (!*end && requested>=20 && requested<=2000) renderInterval=int(requested);
    }
    int nextFrame=started+renderInterval,frames=0;
    int lastProgress=started,stoppedTicks=0,nextSample=5000;
    while (map.GetTime()-started<timeLimit && valid && stoppedTicks<3000 && !FLAG(g_Flags,GFLAG_EXITLOOP)) {
        if (FLAG(map.m_Flags,MMFLAG_DIALOG_MODE)) map.LeaveDialogMode();
        form.Takt(10);
        const int time=map.GetTime();
        stoppedTicks=time==lastProgress ? stoppedTicks+1 : 0;
        lastProgress=time;
        if (renderInterval && time>=nextFrame) {
            form.Draw();
            nextFrame=time+renderInterval;
            ++frames;
        }
        if (time-started>=nextSample) {
            sample(time-started);
            nextSample+=5000;
        }
    }
    const int elapsed=map.GetTime()-started;
    const bool finished=FLAG(g_Flags,GFLAG_EXITLOOP)!=0;
    sample(elapsed);
    fprintf(log.get(),"Full battle outcome: result=%s sim_ms=%d wall_ms=%llu valid_budget=%d frames=%d\n",
        finished ? (FLAG(map.m_Flags,MMFLAG_WIN) ? "victory" : "defeat") :
            elapsed>=timeLimit ? "timeout" : "simulation_stopped",
        elapsed,GetTickCount64()-wallStart,int(valid),frames);
    return valid && (finished || elapsed>=timeLimit) ? 0 : 1;
}

static int TestFourArmyBattle(CFormMatrixGame &form, const wchar_t *report, bool capacityOnly)
{
    std::unique_ptr<FILE, decltype(&fclose)> log(_wfopen(report, L"a"), &fclose);
    if (!log) return 2;
    int robotsPerSide=250;
    wchar_t rosterSize[12];
    const DWORD rosterLength=GetEnvironmentVariableW(L"PB_BATTLE_ROBOTS_PER_SIDE",rosterSize,_countof(rosterSize));
    if (rosterLength) {
        if (rosterLength>=_countof(rosterSize)) return 2;
        wchar_t *end=nullptr;
        const long count=wcstol(rosterSize,&end,10);
        if (end==rosterSize || *end || count<1 || count>MAX_ROBOTS) return 2;
        robotsPerSide=int(count);
    }
    constexpr int factions = 4;
    struct ReleaseCore {
        void operator()(SObjectCore *core) const { core->Release(); }
    };
    struct Member {
        std::unique_ptr<SObjectCore, ReleaseCore> core;
        D3DXVECTOR2 initial;
        D3DXVECTOR2 lastPosition;
        float initialHP;
        int lastMoveTick = 0;
        int firstMotionMs = 0;
        bool moved = false;
        bool fired = false;
        bool damaged = false;
        bool destroyed = false;
    };
    std::array<std::vector<Member>, factions> roster;
    for (auto *obj = CMatrixMapStatic::GetFirstLogic(); obj; obj = obj->GetNextLogic()) {
        if (!obj->IsLiveRobot()) continue;
        const int faction = obj->GetSide();
        if (faction < 1 || faction > factions) return 2;
        const auto *robot = obj->AsRobot();
        const D3DXVECTOR2 position(robot->m_PosX, robot->m_PosY);
        roster[faction - 1].push_back({std::unique_ptr<SObjectCore, ReleaseCore>(obj->GetCore(DEBUG_CALL_INFO)),
            position, position, robot->GetHitPoint()});
    }
    bool valid = true;
    for (int faction = 0; faction < factions; ++faction) {
        fprintf(log.get(), "Army %d starts with %zu robots.\n", faction + 1, roster[faction].size());
        valid = valid && roster[faction].size() == robotsPerSide;
        for (int other = 0; other < faction; ++other)
            valid = valid && g_MatrixMap->AreBattleOpponents(faction + 1, other + 1);
    }
    fflush(log.get());
    if (!valid) return 2;

    SETFLAG(g_MatrixMap->m_Flags, MMFLAG_AUTOMATIC_MODE);
    if (FLAG(g_MatrixMap->m_Flags, MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
    if (capacityOnly) {
        const int start = g_MatrixMap->GetTime();
        for (int faction = 1; faction <= factions; ++faction) {
            auto *side = g_MatrixMap->GetSideById(faction);
            const bool room = side->HasRobotCapacity();
            fprintf(log.get(),"Robot capacity: side=%d count=%d room=%d hard_limit=%d\n",
                faction,robotsPerSide,int(room),MAX_ROBOTS);
            valid &= room == (robotsPerSide < MAX_ROBOTS);
        }
        for (int tick = 0; tick < 200 && !FLAG(g_Flags,GFLAG_EXITLOOP); ++tick) form.Takt(10);
        const int elapsed = g_MatrixMap->GetTime() - start;
        fprintf(log.get(),"Robot capacity: simulation_ms=%d\n",elapsed);
        return valid && elapsed >= 2000 ? 0 : 1;
    }
    int ticks = 4500;
    wchar_t duration[24];
    const DWORD length = GetEnvironmentVariableW(L"PB_BATTLE_TICKS", duration, _countof(duration));
    if (length && length < _countof(duration))
        ticks = (std::min)((std::max)(_wtoi(duration), 1), 12000);
    wchar_t traceFlag[2];
    const bool traceWaits=GetEnvironmentVariableW(L"PB_BATTLE_WAIT_TRACE",traceFlag,_countof(traceFlag))==1 && traceFlag[0]==L'1';
    auto &scheduler = g_MatrixMap->m_BridgeUnderpasses;
    scheduler.MeasureRouteQueue(true);
    const int simStart = g_MatrixMap->GetTime();
    const ULONGLONG wallStart = GetTickCount64();
    size_t queuePeak = 0, searchWork = 0;
    for (int tick = 1; tick <= ticks && !FLAG(g_Flags, GFLAG_EXITLOOP); ++tick) {
        form.Takt(10);
        const auto sample = scheduler.LastRouteQueueSample();
        queuePeak = (std::max)(queuePeak, sample.pending);
        searchWork += sample.work;
        if (tick % 10 == 0 || tick == ticks) {
            std::array<int,factions> waiting{};
            for (int faction=0;faction<factions;++faction) {
                for (auto &member : roster[faction]) {
                    auto *obj = member.core->m_Object;
                    if (!obj || !obj->IsLiveRobot()) {
                        member.destroyed = true;
                        continue;
                    }
                    auto *robot = obj->AsRobot();
                    const D3DXVECTOR2 position(robot->m_PosX, robot->m_PosY);
                    const auto displacement = position - member.initial;
                    if (!member.firstMotionMs && D3DXVec2LengthSq(&displacement)>=1.f)
                        member.firstMotionMs=tick*10;
                    member.moved |= D3DXVec2LengthSq(&displacement) >= 20.f * 20.f;
                    const auto step = position - member.lastPosition;
                    if (D3DXVec2LengthSq(&step) >= 1.f) {
                        member.lastMoveTick = tick;
                        member.lastPosition = position;
                    }
                    if (tick%500==0 && tick-member.lastMoveTick>=200 &&
                        g_MatrixMap->GetTime()-robot->GetEnv()->m_LastFire>=2000) {
                        CPoint goal;
                        if (robot->GetMoveToCoords(goal)) {
                            ++waiting[faction];
                            if (traceWaits) {
                                fprintf(log.get(),"sim_ms=%d ",g_MatrixMap->GetTime()-simStart);
                                robot->ReportNavigationWait(log.get(),goal);
                            }
                        }
                    }
                    member.damaged |= robot->GetHitPoint() < member.initialHP;
                    for (int weapon = 0; !member.fired && weapon < robot->GetWeaponCount(); ++weapon) {
                        const auto &gun = robot->GetWeapon(weapon);
                        member.fired = gun.ActiveDirectWeapon() && gun.m_Heat > 0;
                    }
                }
            }
            if (tick%500==0)
                fprintf(log.get(),"Traffic checkpoint: sim_ms=%d pending_without_motion_2s=%d,%d,%d,%d queue=%zu\n",
                    g_MatrixMap->GetTime()-simStart,waiting[0],waiting[1],waiting[2],waiting[3],sample.pending);
        }
        if (tick % 200 == 0) {
            fprintf(log.get(), "Battle progress: sim_ms=%d wall_ms=%llu queue=%zu peak=%zu\n",
                g_MatrixMap->GetTime() - simStart, GetTickCount64() - wallStart, sample.pending, queuePeak);
            fflush(log.get());
        }
    }
    const auto queueRemaining = scheduler.LastRouteQueueSample().pending;
    scheduler.MeasureRouteQueue(false);
    const int simulated = g_MatrixMap->GetTime() - simStart;
    valid = simulated >= ticks * 10;
    fprintf(log.get(), "Battle duration: sim_ms=%d wall_ms=%llu queue_peak=%zu queue_end=%zu search_work=%zu\n",
        simulated, GetTickCount64() - wallStart, queuePeak, queueRemaining, searchWork);
    for (int faction = 0; faction < factions; ++faction) {
        int moved = 0, fired = 0, damaged = 0, destroyed = 0, pendingWithoutMotion = 0;
        std::vector<int> firstMotion;
        for (const auto &member : roster[faction]) {
            if (member.firstMotionMs) firstMotion.push_back(member.firstMotionMs);
            moved += member.moved;
            fired += member.fired;
            damaged += member.damaged || member.destroyed;
            destroyed += member.destroyed;
            auto *obj = member.core->m_Object;
            if (obj && obj->IsLiveRobot() && simulated / 10 - member.lastMoveTick >= 200) {
                auto *robot = obj->AsRobot();
                CPoint goal;
                if (robot->GetMoveToCoords(goal) && g_MatrixMap->GetTime()-robot->GetEnv()->m_LastFire>=2000) {
                    ++pendingWithoutMotion;
                    robot->ReportNavigationWait(log.get(),goal);
                }
            }
        }
        fprintf(log.get(), "Army %d: moved=%d fired=%d damaged=%d destroyed=%d "
            "pending_without_motion_2s=%d\n", faction + 1, moved, fired, damaged, destroyed, pendingWithoutMotion);
        std::sort(firstMotion.begin(),firstMotion.end());
        const auto percentile=[&](size_t percent) {
            return firstMotion.empty() ? 0 : firstMotion[(firstMotion.size()*percent+99)/100-1];
        };
        fprintf(log.get(),"First motion: side=%d count=%zu p50_ms=%d p95_ms=%d\n",
            faction+1,firstMotion.size(),percentile(50),percentile(95));
        valid = valid && moved >= robotsPerSide / 2 && fired > 0 && damaged > 0;
    }
    return valid ? 0 : 1;
}

static int TestShelteredRoute(const wchar_t *report)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    constexpr int chassis=RUK_CHASSIS_PNEUMATIC-1,size=ROBOT_MOVECELLS_PER_SIZE;
    const CPoint start(32,56),goal(53,56);
    const std::vector<SGroundThreat> threats{{44.f,58.f,8.f}};
    const int first=g_MatrixMap->ZoneFindNear(chassis,start.x,start.y);
    const int last=g_MatrixMap->ZoneFindNear(chassis,goal.x,goal.y);
    if (first<0 || last<0) return 2;
    std::vector<int> zones(g_MatrixMap->m_RN.m_ZoneCnt);
    const int zoneCount=first==last ? 1 : g_MatrixMap->FindPathInZone(chassis,first,last,nullptr,0,zones.data(),false);
    if (zoneCount<=0) return 2;
    zones[0]=first;
    zones.resize(zoneCount);
    const auto test=[&](const std::vector<SGroundThreat> &risk) {
        const char *reason=nullptr;
        CPoint path[MatrixPathMoveMax];
        int work=12000;
        const int length=g_MatrixMap->FindLocalPath(chassis,size,start,zones,goal,path,{}, {},reason,true,work,risk);
        if (length<2 || !(path[length-1]==goal)) return -1;
        int total=0;
        for (int i=1;i<length;++i) {
            auto cell=path[i-1];
            const int dx=(path[i].x>cell.x)-(path[i].x<cell.x);
            const int dy=(path[i].y>cell.y)-(path[i].y<cell.y);
            while (!(cell==path[i])) {
                cell.x+=dx;
                cell.y+=dy;
                for (const auto &threat : threats) total+=threat.Exposure(cell.x+size*.5f,cell.y+size*.5f);
            }
        }
        return total;
    };
    const int normal=test({}),sheltered=test(threats);
    fprintf(log.get(),"Route exposure: standard=%d sheltered=%d\n",normal,sheltered);
    return sheltered>=0 && normal>sheltered ? 0 : 1;
}

static int TestShelteredLayeredRoute(const wchar_t *report)
{
    std::unique_ptr<FILE,decltype(&fclose)> log(_wfopen(report,L"a"),&fclose);
    if (!log) return 2;
    auto &map=*g_MatrixMap;
    auto &bridge=map.m_BridgeUnderpasses;
    constexpr int chassis=RUK_CHASSIS_PNEUMATIC-1,center=ROBOT_MOVECELLS_PER_SIZE/2;
    const auto floor=[&](SBridgeWaypoint step) {
        return map.GetRobotSurfaceZ((step.x+center)*GLOBAL_SCALE_MOVE,(step.y+center)*GLOBAL_SCALE_MOVE,step.lower);
    };
    const SBridgeWaypoint roof{42,56,false}, under{42,56,true}, approach{34,56,true};
    SGroundThreat deckThreat{44.f,58.f,20.f,floor(roof)};
    const int exposed=bridge.RouteExposure(map,roof,floor(roof),{deckThreat});
    const int covered=bridge.RouteExposure(map,under,floor(under),{deckThreat});
    const int approachRisk=bridge.RouteExposure(map,approach,floor(approach),{deckThreat});
    deckThreat.indirectRadius=deckThreat.radius;
    const int indirect=bridge.RouteExposure(map,under,floor(under),{deckThreat});

    const SBridgeWaypoint start{36,56,true};
    const SBridgeGoal goal{56,56,EBridgeGoalSurface::Upper};
    const std::vector<SGroundThreat> threats{{52.f,58.f,8.f,floor({50,56,false})}};
    const auto search=[&](const std::vector<SGroundThreat> &risk) {
        const auto id=bridge.QueueRoute(start,goal,chassis,false,{},risk);
        std::vector<SBridgeWaypoint> path;
        auto result=EBridgeRouteResult::Pending;
        for (int tick=0;tick<100 && result==EBridgeRouteResult::Pending;++tick) {
            bridge.AdvanceRoutes(map);
            result=bridge.TakeRoute(id,path);
        }
        bridge.CancelRoute(id);
        if (result!=EBridgeRouteResult::Found || path.empty() || !path.front().lower ||
            path.back().lower || path.back().x!=goal.x || path.back().y!=goal.y)
            return -1;
        int exposure=0;
        for (const auto &step : path) exposure+=bridge.RouteExposure(map,step,floor(step),threats);
        fprintf(log.get(),"Layered route: sheltered=%d steps=%zu exposure=%d\n",!risk.empty(),path.size(),exposure);
        return exposure;
    };
    const int standard=search({}), sheltered=search(threats);
    fprintf(log.get(),"Layer cover: deck=%d under=%d open_approach=%d indirect=%d\n",
        exposed,covered,approachRisk,indirect);
    return exposed>0 && covered==0 && approachRisk>0 && indirect>0 &&
        sheltered>=0 && sheltered<standard ? 0 : 1;
}

static int RunStandalone(HINSTANCE hInstance);
int TestFactionThreatMemory(const wchar_t *report);
int TestFactionKnowledge(const wchar_t *report);
int TestFactionReserve(const wchar_t *report);
int TestCoveredRetreat(CFormMatrixGame &form,const wchar_t *report,bool cancel);
int TestAutonomousRetreat(CFormMatrixGame &form,const wchar_t *report,EAutonomousRetreatTest mode);

extern "C" MATRIXGAMEDLL_API int __cdecl PBRunPlaytest(HINSTANCE instance)
{
    return RunStandalone(instance);
}

int APIENTRY _tWinMain(HINSTANCE instance, HINSTANCE, LPTSTR, int)
{
    return RunStandalone(instance);
}

static int RunStandalone(HINSTANCE hInstance)
{


    //CBitmap b,bb;
    //b.LoadFromPNG(L"test.png");
    //bb.CreateRGB(b.SizeX(), b.SizeY());
    //bb.Copy(CPoint(0,0), b.Size(), b, CPoint(0,0));
    //bb.SaveInDDSUncompressed(L"out.dds");

    //CBuf bla;
    //bla.LoadFromFile(L"test.dds");
    //BYTE *data = (BYTE *)bla.Get();
    //DDSURFACEDESC2 *desc = (DDSURFACEDESC2 *)(data + 4);

    //int x = FP_NORM_TO_BYTE2(1.0f);
    //x = FP_NORM_TO_BYTE2(0.9999f);
    //x = FP_NORM_TO_BYTE2(0.5f);
    //x = FP_NORM_TO_BYTE2(0.1f);
    //x = FP_NORM_TO_BYTE2(0.0f);
    //x = FP_NORM_TO_BYTE2(2.0f);
    //x = FP_NORM_TO_BYTE2(200.6f);
    //x = FP_NORM_TO_BYTE2(255.6f);
    //x = FP_NORM_TO_BYTE2(256.6f);


    //float t,k;
    //k = 10.0f; FP_INV(t, k);
    //k = 20.0f; FP_INV(t, k);
    //k = 25.0f; FP_INV(t, k);

    const wchar *cmd = GetCommandLineW();

    int numarg;
    wchar **args = CommandLineToArgvW(cmd,&numarg);
    if (!args)
        return 2;
    if (numarg > 1 && wcscmp(args[1], L"--playtest-protocol") == 0)
    {
        FILE *file = numarg == 3 ? _wfopen(args[2], L"w") : nullptr;
        LocalFree(args);
        if (!file) return 2;
        const int written = fputs("PBMatrixGame.Playtest/1\n", file);
        const int closed = fclose(file);
        return written == EOF || closed != 0 ? 2 : 0;
    }
    if ((numarg == 3 || numarg == 5) && wcscmp(args[1], L"--test-map-lua") == 0)
    {
        int status = TestBattleLua(args[2]);
        LocalFree(args);
        return status;
    }
    if ((numarg == 3 || numarg == 5) && wcscmp(args[1], L"--test-navigation") == 0)
    {
        int status = TestNavigationQueue(args[2]);
        LocalFree(args);
        return status;
    }
    if ((numarg == 4 || numarg == 5) && wcscmp(args[1], L"--check-map-lua") == 0)
    {
        int status = CheckBattleLua(args[2], args[3]);
        LocalFree(args);
        return status;
    }
    if (numarg == 4 && wcscmp(args[1], L"--check-reinforcements") == 0)
    {
        int status = CheckReinforcementPresets(args[2], args[3]);
        LocalFree(args);
        return status;
    }
    if (numarg == 4 && wcscmp(args[1], L"--check-resources") == 0)
    {
        int status = CheckBattleResources(args[2], args[3]);
        LocalFree(args);
        return status;
    }
    const bool testDeckFormation = numarg == 5 && wcscmp(args[1], L"--test-deck-formation") == 0;
    const bool testAttackDetour = numarg == 5 && wcscmp(args[1], L"--test-attack-move-detour") == 0;
    const bool testAttackPortal = numarg == 5 && wcscmp(args[1], L"--test-attack-move-portal") == 0;
    const bool testAttackTunnel = numarg == 5 && wcscmp(args[1], L"--test-attack-move-tunnel") == 0;
    const bool testAttackChamber = numarg == 5 && wcscmp(args[1], L"--test-attack-move-chamber") == 0;
    const bool testAttackMove = testAttackDetour || testAttackPortal || testAttackTunnel || testAttackChamber ||
        (numarg == 5 && wcscmp(args[1], L"--test-attack-move") == 0);
    const bool testRamp = numarg == 5 && wcscmp(args[1], L"--test-ramp-orders") == 0;
    const bool testFormationMerge = numarg == 5 && wcscmp(args[1], L"--test-ground-formation-merge") == 0;
    const bool testFormation = testFormationMerge ||
        (numarg == 5 && wcscmp(args[1], L"--test-ground-formation") == 0);
    const bool testTunnelCrossing = numarg == 5 && wcscmp(args[1], L"--test-tunnel-crossing") == 0;
    const bool testTunnelApproaches = numarg == 5 && wcscmp(args[1], L"--test-tunnel-opposing-approaches") == 0;
    const bool testTunnelCancel = numarg == 5 && wcscmp(args[1], L"--test-tunnel-cancel") == 0;
    const bool testTunnelLoss = numarg == 5 && wcscmp(args[1], L"--test-tunnel-loss") == 0;
    const bool testTunnelHostileExit = numarg == 5 && wcscmp(args[1], L"--test-tunnel-hostile-exit") == 0;
    const bool testTunnelBackout = testTunnelHostileExit ||
        (numarg == 5 && wcscmp(args[1], L"--test-tunnel-backout") == 0);
    const bool testBentCrossing = numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-crossing") == 0;
    const bool testBentProfiles = numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-profiles") == 0;
    const bool testBentBackout = numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-backout") == 0;
    const bool testTunnelPocketResume = numarg == 5 && wcscmp(args[1], L"--test-tunnel-pocket-resume") == 0;
    const bool testTunnelPocketBlocked = numarg == 5 && wcscmp(args[1], L"--test-tunnel-pocket-blocked") == 0;
    const bool testTunnelPockets = numarg == 5 && wcscmp(args[1], L"--test-tunnel-pockets") == 0;
    const bool testTunnelPocketsOccupied = numarg == 5 && wcscmp(args[1], L"--test-tunnel-pockets-occupied") == 0;
    const bool testTunnelPocket = testTunnelPocketResume || testTunnelPocketBlocked || testTunnelPockets || testTunnelPocketsOccupied ||
        (numarg == 5 && wcscmp(args[1], L"--test-tunnel-pocket") == 0);
    const bool testTunnelJunctionStop = numarg == 5 && wcscmp(args[1], L"--test-tunnel-junction-stop") == 0;
    const bool testLinkedJunctions = numarg == 5 && wcscmp(args[1], L"--test-tunnel-linked-junctions") == 0;
    const bool testTunnelCrossroads = testLinkedJunctions ||
        (numarg == 5 && wcscmp(args[1], L"--test-tunnel-crossroads") == 0);
    const bool testTunnelJunction = testTunnelJunctionStop || testTunnelCrossroads ||
        (numarg == 5 && wcscmp(args[1], L"--test-tunnel-junction") == 0);
    const bool testLaneAllied = numarg == 5 && wcscmp(args[1], L"--test-lane-allied") == 0;
    const bool testLaneDiplomacy = testLaneAllied || (numarg == 5 && wcscmp(args[1], L"--test-lane-hostile") == 0);
    const bool testGroundBackoutRearBlocked = numarg == 5 && wcscmp(args[1], L"--test-ground-backout-rear-blocked") == 0;
    const bool testGroundBackout = testGroundBackoutRearBlocked ||
        (numarg == 5 && wcscmp(args[1], L"--test-ground-backout") == 0);
    const bool testLayerControl = numarg == 5 && wcscmp(args[1], L"--test-layer-control") == 0;
    const bool testBentCombatLoss = numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-combat-loss") == 0;
    const bool testBentFaction = numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-faction") == 0;
    const bool testBentReinforcements = numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-reinforcements") == 0;
    const bool testBentCombat = testBentCombatLoss || testBentFaction || testBentReinforcements ||
        (numarg == 5 && wcscmp(args[1], L"--test-bent-tunnel-combat") == 0);
    const bool testBridgeTraffic = testTunnelCrossing || testTunnelApproaches || testTunnelCancel || testTunnelLoss || testTunnelBackout ||
        testBentCrossing || testBentBackout || testBentProfiles || testTunnelPocket || testTunnelJunction || testLaneDiplomacy ||
        testGroundBackout || testLayerControl;
    const bool testNavigationStress = numarg == 5 && wcscmp(args[1], L"--test-navigation-500") == 0;
    const bool testRobotCapacity = numarg == 5 && wcscmp(args[1], L"--test-robot-capacity") == 0;
    const bool testFourArmyBattle = testRobotCapacity || (numarg == 5 && wcscmp(args[1], L"--test-four-army-battle") == 0);
    const bool testFullFactionBattle=numarg==5 && wcscmp(args[1],L"--test-full-faction-battle")==0;
    const bool testRepair = numarg == 5 && wcscmp(args[1], L"--test-tactical-repair") == 0;
    const bool testRiskOrders = numarg == 5 && wcscmp(args[1], L"--test-risk-orders") == 0;
    const bool testLayeredRiskOrders=numarg==5 && wcscmp(args[1],L"--test-layered-risk-orders")==0;
    const bool testGroundOrders = testDeckFormation || testAttackMove || testRamp || testFormation || testNavigationStress || testRiskOrders || testLayeredRiskOrders ||
        (numarg == 5 && wcscmp(args[1], L"--test-ground-orders") == 0);
    const bool testBaseExit = numarg == 5 && wcscmp(args[1], L"--test-base-exit") == 0;
    const bool testBaseCaptureCancel = numarg == 5 && wcscmp(args[1], L"--test-base-capture-cancel") == 0;
    const bool testBaseCapture = testBaseCaptureCancel ||
        (numarg == 5 && wcscmp(args[1], L"--test-base-capture") == 0);
    const bool testTacticalFog = numarg == 5 && wcscmp(args[1], L"--test-tactical-fog") == 0;
    const bool testFlank = numarg == 5 && wcscmp(args[1], L"--test-tactical-flank") == 0;
    const bool testFan = numarg == 5 && wcscmp(args[1], L"--test-tactical-fan") == 0;
    const bool testArtillery = numarg == 5 && wcscmp(args[1], L"--test-tactical-mortar") == 0;
    const bool testFireAllocation = numarg == 5 && wcscmp(args[1], L"--test-tactical-volley") == 0;
    const bool testLayeredShelter=numarg==5 && wcscmp(args[1],L"--test-sheltered-layered-route")==0;
    const bool testThreatMemory=numarg==5 && wcscmp(args[1],L"--test-threat-memory")==0;
    const bool testFactionKnowledge=numarg==5 && wcscmp(args[1],L"--test-faction-knowledge")==0;
    const bool testFactionReserve=numarg==5 && wcscmp(args[1],L"--test-faction-reserve")==0;
    const bool testControlAuthority=numarg==5 && wcscmp(args[1],L"--test-control-authority")==0;
    const bool testObserver=numarg==5 && wcscmp(args[1],L"--test-observer")==0;
    const bool testFactionCaptureFallback=numarg==5 && wcscmp(args[1],L"--test-faction-capture-fallback")==0;
    const bool testSheltered = testFactionCaptureFallback || testFactionKnowledge || testFactionReserve ||
        testObserver || testControlAuthority || testThreatMemory || testLayeredShelter ||
        (numarg == 5 && wcscmp(args[1], L"--test-sheltered-route") == 0);
    const bool testCancelRetreat = numarg == 5 && wcscmp(args[1], L"--test-cancel-retreat") == 0;
    const bool testRetreatHold = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-hold") == 0;
    const bool testAutonomousRetreat = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat") == 0;
    const bool testCoverLoss = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-cover-loss") == 0;
    const bool testConcurrentRetreat = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-concurrent") == 0;
    const bool testInterruptedRetreat = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-interrupted") == 0;
    const bool testTunnelRetreat = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-tunnel") == 0;
    const bool testLowerRetreat = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-lower") == 0;
    const bool testRedirectRetreat = numarg == 5 && wcscmp(args[1], L"--test-autonomous-retreat-redirect") == 0;
    const bool testNpcRetreat = testRetreatHold || testAutonomousRetreat || testCoverLoss ||
        testConcurrentRetreat || testInterruptedRetreat || testTunnelRetreat || testLowerRetreat || testRedirectRetreat;
    const bool testRetreat = testCancelRetreat || testNpcRetreat ||
        (numarg == 5 && wcscmp(args[1], L"--test-covered-retreat") == 0);
    const bool testTactics = testArtillery || testFireAllocation || testFlank || testFan || testTacticalFog ||
        (numarg == 5 && wcscmp(args[1], L"--test-tactical-attack") == 0);
    const bool playtest = testFullFactionBattle || testFourArmyBattle || testRepair || testGroundOrders || testBridgeTraffic || testBentCombat || testBaseCapture ||
        testBaseExit || testTactics || testSheltered || testRetreat ||
        (numarg > 1 && wcscmp(args[1], L"--playtest") == 0);
    if (playtest && (numarg < 3 || !args[2][0]))
    {
        LocalFree(args);
        return 2;
    }
    wchar *map = playtest ? args[2] : (numarg > 1 ? args[1] : NULL);
    const wchar *playtestLog = playtest && numarg > 3 ? args[3] : NULL;
    auto logPlaytest = [playtestLog](const char *status)
    {
        if (!playtestLog) return;
        FILE *file = _wfopen(playtestLog, L"a");
        if (!file) return;
        fprintf(file, "%s\n", status);
        fclose(file);
    };
    int exitCode = 1;
    logPlaytest("Loading playtest map.");
    if (playtestLog) StartBattleStartupTrace(map, playtestLog);

	try {

        unsigned battleSeed=0;
        wchar_t intro[16] = {};
        if (testFullFactionBattle) {
            wchar_t difficulty[4]{};
            if (GetEnvironmentVariableW(L"PB_TEST_DIFFICULTY",difficulty,_countof(difficulty))==2 &&
                difficulty[0]>=L'0' && difficulty[0]<=L'9' && difficulty[1]>=L'0' && difficulty[1]<=L'9')
                swprintf_s(intro,L"1%lsGo! Go! Go!",difficulty);
            wchar_t value[16]{};
            const DWORD size=GetEnvironmentVariableW(L"PB_TEST_SEED",value,_countof(value));
            if (size>0 && size<_countof(value)) battleSeed=wcstoul(value,nullptr,10);
        }
		srand(testFullFactionBattle ? battleSeed : testFourArmyBattle || testFactionKnowledge || testFactionReserve || testControlAuthority || testFactionCaptureFallback || testRepair || testGroundOrders || testBridgeTraffic || testBentCombat ||
            testBaseExit || testBaseCapture || testTactics || testRetreat ||
            (playtest && GetEditorCapture().fixedSeed) ? 0u : (unsigned)time(NULL));

		MatrixGameInit(hInstance, NULL, map, NULL, NULL, intro[0] ? intro : nullptr, NULL, NULL, NULL, playtest);
        if (playtest) {
            char sides[48];
            snprintf(sides, sizeof(sides), "Battle sides: %d (+ neutral).", g_MatrixMap->m_SideCnt);
            logPlaytest(sides);
            for (int i = 0; i < g_MatrixMap->m_SideCnt; ++i) {
                const CMatrixSideUnit &side = g_MatrixMap->m_Side[i];
                char description[256];
                snprintf(description, sizeof(description), "Side %d: %s (#%06X).", side.m_Id,
                         CStr(side.m_Name).Get(), unsigned(side.m_Color));
                logPlaytest(description);
            }
            int links = 0;
            for (int i = 0; i < g_MatrixMap->m_SideCnt; ++i)
                for (int j = i + 1; j < g_MatrixMap->m_SideCnt; ++j) {
                    const int a = g_MatrixMap->m_Side[i].m_Id, b = g_MatrixMap->m_Side[j].m_Id;
                    if (!g_MatrixMap->AreBattleAllies(a, b) || ++links > 40) continue;
                    char alliance[64];
                    snprintf(alliance, sizeof(alliance), "Battle alliance: %d / %d.", a, b);
                    logPlaytest(alliance);
                }
        }

		CFormMatrixGame * formgame=HNew(NULL) CFormMatrixGame();
		FormChange(formgame);

		timeBeginPeriod(1);

//DWORD * buf=(DWORD *)HAlloc(124,NULL);
//*(buf-1)=1;
//HFree(buf,NULL);

        if (map && !playtest)
        {
            FILE *file;
            file = fopen("calcvis.log","a");
            CStr name(g_MatrixMap->MapName(), g_MatrixHeap);
            fwrite(name.Get(), name.Len(),1, file);
            fwrite(" ...", 4,1, file);
            fclose(file);

            g_MatrixMap->CalcVis();

            file = fopen("calcvis.log","a");
            fwrite("done\n", 5,1, file);
            fclose(file);

            
            

        } else
        {
            if (playtest) {
                char playerInfo[64];
                sprintf_s(playerInfo, "Player faction: %d.", g_MatrixMap->GetPlayerSide()->m_Id);
                logPlaytest(playerInfo);
            }
            logPlaytest("Playtest running.");
            if (testFullFactionBattle)
                exitCode=TestFullFactionBattle(*formgame,playtestLog,battleSeed);
            else if (testFourArmyBattle)
                exitCode = TestFourArmyBattle(*formgame, playtestLog, testRobotCapacity);
            else if (testRepair)
                exitCode = TestTacticalRepair(*formgame, playtestLog);
            else if (testGroundOrders) {
                const auto mode=testDeckFormation ? EGroundOrderTest::Deck : testAttackDetour ? EGroundOrderTest::AttackDetour :
                    testAttackPortal ? EGroundOrderTest::AttackPortal : testAttackTunnel ? EGroundOrderTest::AttackTunnel :
                    testAttackChamber ? EGroundOrderTest::AttackChamber : testAttackMove ? EGroundOrderTest::AttackMove :
                    testRamp ? EGroundOrderTest::Ramp :
                    testFormationMerge ? EGroundOrderTest::FormationMerge : testFormation ? EGroundOrderTest::Formation :
                    testLayeredRiskOrders ? EGroundOrderTest::LayeredSheltered :
                    testRiskOrders ? EGroundOrderTest::Sheltered :
                    testNavigationStress ? EGroundOrderTest::Stress : EGroundOrderTest::Individual;
                exitCode=TestGroundOrders(*formgame,playtestLog,mode);
            }
            else if (testLayerControl)
                exitCode=TestLayerControl(*formgame,playtestLog);
            else if (testGroundBackout)
                exitCode=TestGroundBackout(*formgame,playtestLog,testGroundBackoutRearBlocked);
            else if (testLaneDiplomacy)
                exitCode=TestLaneDiplomacy(*formgame,playtestLog,testLaneAllied);
            else if (testTunnelJunction)
                exitCode=TestBridgeJunction(*formgame,playtestLog,testTunnelJunctionStop,testTunnelCrossroads,testLinkedJunctions);
            else if (testTunnelPocket)
                exitCode=TestBridgePassingPocket(*formgame,playtestLog,testTunnelPocketResume ? EBridgePocketTest::Resume :
                    testTunnelPocketBlocked ? EBridgePocketTest::Blocked :
                    testTunnelPocketsOccupied ? EBridgePocketTest::MultipleOccupied :
                    testTunnelPockets ? EBridgePocketTest::Multiple : EBridgePocketTest::Crossing);
            else if (testBridgeTraffic)
                exitCode=TestBridgeTraffic(*formgame,playtestLog,testTunnelCancel ? EBridgeTrafficTest::Cancel :
                    testTunnelLoss ? EBridgeTrafficTest::Loss :
                    (testTunnelBackout || testBentBackout) ? EBridgeTrafficTest::Backout :
                    testTunnelApproaches ? EBridgeTrafficTest::Approaches : EBridgeTrafficTest::Crossing,
                    testBentCrossing || testBentBackout || testBentProfiles,testTunnelHostileExit,
                    testBentProfiles ? 27 : (testBentCrossing || testBentBackout ? 5 : 0));
            else if (testBentCombat)
                exitCode=TestBridgeCombat(*formgame,playtestLog,testBentReinforcements ? EBridgeCombatTest::Reinforcements :
                    testBentFaction ? EBridgeCombatTest::Faction :
                    testBentCombatLoss ? EBridgeCombatTest::DirectedFireLoss : EBridgeCombatTest::DirectedFire);
            else if (testBaseExit)
                exitCode=TestBaseExit(*formgame,playtestLog);
            else if (testBaseCapture)
                exitCode=TestBaseCapture(*formgame,playtestLog,testBaseCaptureCancel);
            else if (testArtillery || testFireAllocation)
                exitCode=TestTacticalFire(*formgame,playtestLog,testArtillery);
            else if (testTactics)
                exitCode=TestTacticalAttack(*formgame,playtestLog,testTacticalFog,testFlank,testFan);
            else if (testFactionCaptureFallback)
                exitCode=TestFactionCaptureFallback(*formgame,playtestLog);
            else if (testObserver || testThreatMemory || testFactionKnowledge || testFactionReserve || testControlAuthority) {
                RESETFLAG(g_MatrixMap->m_Flags,MMFLAG_AUTOMATIC_MODE);
                if (FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
                formgame->Takt(10);
                if (testObserver) exitCode=TestObserver(*formgame,playtestLog);
                else if (testFactionKnowledge) exitCode=TestFactionKnowledge(playtestLog);
                else if (testFactionReserve) exitCode=TestFactionReserve(playtestLog);
                else if (testControlAuthority) exitCode=TestControlAuthority(*formgame,playtestLog);
                else exitCode=TestFactionThreatMemory(playtestLog);
            }
            else if (testSheltered)
                exitCode=testLayeredShelter ? TestShelteredLayeredRoute(playtestLog) : TestShelteredRoute(playtestLog);
            else if (testNpcRetreat) {
                const auto mode=testRetreatHold ? EAutonomousRetreatTest::Hold :
                    testCoverLoss ? EAutonomousRetreatTest::CoverLoss :
                    testInterruptedRetreat ? EAutonomousRetreatTest::Interrupted :
                    testConcurrentRetreat ? EAutonomousRetreatTest::Concurrent :
                    testTunnelRetreat ? EAutonomousRetreatTest::Tunnel :
                    testLowerRetreat ? EAutonomousRetreatTest::Lower :
                    testRedirectRetreat ? EAutonomousRetreatTest::Redirect : EAutonomousRetreatTest::Retreat;
                exitCode=TestAutonomousRetreat(*formgame,playtestLog,mode);
            }
            else if (testRetreat)
                exitCode=TestCoveredRetreat(*formgame,playtestLog,testCancelRetreat);
            else if (playtest && EditorCapturePending())
            {
                // A hidden comparison window may never become active in the normal loop.
                const int ticks=GetEditorCapture().ticksBeforeCapture;
                if (ticks>0 && FLAG(g_MatrixMap->m_Flags,MMFLAG_DIALOG_MODE)) g_MatrixMap->LeaveDialogMode();
                const int startedAt=g_MatrixMap->GetTime();
                for (int i=0;i<ticks && !FLAG(g_Flags,GFLAG_EXITLOOP);++i)
                    formgame->Takt(10);
                if (ticks>0) {
                    char simulation[96];
                    sprintf_s(simulation,"Capture simulation: %d/%d ms.",g_MatrixMap->GetTime()-startedAt,ticks*10);
                    logPlaytest(simulation);
                }
                const int frames = GetEditorCapture().framesLeft;
                for (int i = 0; i < frames && EditorCapturePending(); ++i)
                {
                    formgame->Takt(10);
                    formgame->Draw();
                }
            }
            else
                L3GRun();
        }

		timeEndPeriod(1);

		MatrixGameDeinit();

        FormChange(NULL);
        HDelete(CFormMatrixGame, formgame, NULL);


        g_Cache->Clear();
        L3GDeinit();
		CacheDeinit();

        CMain::BaseDeInit();
        if (playtest)
        {
            logPlaytest("Playtest finished.");
            if (!testFullFactionBattle && !testFourArmyBattle && !testRepair && !testGroundOrders && !testBridgeTraffic && !testBentCombat && !testBaseCapture &&
                !testBaseExit && !testTactics && !testSheltered && !testRetreat) exitCode=0;
        }
        
    } catch(CException * ex)
    {
        ClipCursor(NULL);
#ifdef ENABLE_HISTORY
        CDebugTracer::SaveHistory();
#endif
        if (playtest)
        {
            logPlaytest(CStr(ex->Info()).Get());
        }
        else
        {
            g_Cache->Clear();
            L3GDeinit();
            MessageBox(NULL,CStr(ex->Info()).Get(),"Exception:",MB_OK);
        }

		delete ex;
	}
    catch(...)
    {
#ifdef ENABLE_HISTORY
        CDebugTracer::SaveHistory();
#endif
        if (playtest) logPlaytest("Unknown playtest error.");
        else MessageBox(NULL,"Unknown bug :(","Exception:",MB_OK);


    }
    
    ClipCursor(NULL);

    if (playtestLog) CloseBattleStartupTrace();
    LocalFree(args);
    return exitCode;
}

static void static_init(void)
{

    // Base
    CMain::BaseInit();

    // 3G
#ifdef _DEBUG
    D3DResource::StaticInit();
#endif
#if (defined _DEBUG) &&  !(defined _RELDEBUG)
    CHelper::StaticInit();
#endif
    CCacheData::StaticInit();
    CVectorObject::StaticInit();
    CVOShadowProj::StaticInit();
    CVOShadowStencil::StaticInit();
    CBillboard::StaticInit();
    CBillboardLine::StaticInit();
    CForm::StaticInit();


    // Game
    CMatrixProgressBar::StaticInit();
    CMatrixMapStatic::StaticInit();
    CMatrixMapObject::StaticInit();
    CMatrixFlyer::StaticInit();
    CMatrixMapGroup::StaticInit();
    CInterface::StaticInit();
    CMultiSelection::StaticInit();
    CTerSurface::StaticInit();
    CBottomTextureUnion::StaticInit();
    CSkinManager::StaticInit();
    CMatrixHint::StaticInit();
    CInstDraw::StaticInit();
    SInshorewave::StaticInit();

    g_Flags = 0; //GFLAG_FORMACCESS;

}

namespace
{
    struct BattleProfile
    {
        static constexpr auto phaseCount = static_cast<size_t>(EBattlePhase::Count);
        static constexpr const wchar_t *phaseNames[] = {
            L"perception", L"perception_look", L"perception_radio", L"route_search", L"objects",
            L"route_execution", L"static_collision", L"dynamic_collision", L"side_orders", L"formation", L"attack_slots"
        };
        static_assert(_countof(phaseNames) == phaseCount);
        FILE *file = nullptr;
        long long loadStart = 0;
        double ticksToMs = 0;
        double samples[256];
        long long phaseTicks[phaseCount]{};
        double phaseSamples[phaseCount][_countof(samples)]{};
        unsigned count = 0;
        unsigned total = 0;

        void Open(const wchar *map)
        {
            wchar path[4096];
            const DWORD length = GetEnvironmentVariableW(L"PB_TICK_PROFILE", path, _countof(path));
            if (length && length < _countof(path)) OpenPath(path, map);
        }

        void OpenPath(const wchar *path, const wchar *map)
        {
            LARGE_INTEGER frequency;
            if (!QueryPerformanceFrequency(&frequency) || frequency.QuadPart <= 0) return;

            file = _wfopen(path, L"a, ccs=UTF-8");
            if (!file) return;

            ticksToMs = 1000.0 / frequency.QuadPart;
            loadStart = Now();
            fwprintf(file, L"\nmap=%ls\n", map ? map : L"(from config)");
            fflush(file);
        }

        static long long Now()
        {
            LARGE_INTEGER time{};
            QueryPerformanceCounter(&time);
            return time.QuadPart;
        }

        void MapReady(int width, int height, int regions)
        {
            if (!file) return;
            fwprintf(file, L"ready width=%d height=%d regions=%d init_ms=%.3f",
                width, height, regions, (Now() - loadStart) * ticksToMs);
            WriteMemory();
            fwprintf(file, L"\n");
            fflush(file);
        }

        void WriteMemory()
        {
            using ReadMemory = BOOL (WINAPI *)(HANDLE, PPROCESS_MEMORY_COUNTERS, DWORD);
            static const auto read = reinterpret_cast<ReadMemory>(
                GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "K32GetProcessMemoryInfo"));
            PROCESS_MEMORY_COUNTERS_EX info{};
            info.cb = sizeof(info);
            if (read && read(GetCurrentProcess(), reinterpret_cast<PPROCESS_MEMORY_COUNTERS>(&info), sizeof(info)))
            {
                const double mib = 1024.0 * 1024.0;
                fwprintf(file, L" process_private_mib=%.1f process_peak_working_set_mib=%.1f",
                    info.PrivateUsage / mib, info.PeakWorkingSetSize / mib);
            }
        }

        void Flush()
        {
            if (!count) return;
            std::sort(samples, samples + count);
            total += count;
            fwprintf(file, L"tick_batch total=%u samples=%u p50_ms=%.3f p95_ms=%.3f max_ms=%.3f",
                total, count, samples[(count + 1) / 2 - 1],
                samples[(count * 95 + 99) / 100 - 1], samples[count - 1]);
            WriteMemory();
            fwprintf(file, L"\n");
            for (size_t phase = 0; phase < phaseCount; ++phase)
            {
                auto *values = phaseSamples[phase];
                std::sort(values, values + count);
                if (values[count - 1] == 0) continue;
                double sum = 0;
                unsigned active = 0;
                for (unsigned i = 0; i < count; ++i)
                {
                    sum += values[i];
                    active += values[i] > 0;
                }
                fwprintf(file, L"phase name=%ls total=%u active=%u mean_ms=%.3f p95_ms=%.3f active_p95_ms=%.3f max_ms=%.3f\n",
                    phaseNames[phase], total, active, sum / count, values[(count * 95 + 99) / 100 - 1],
                    values[count - active + (active * 95 + 99) / 100 - 1], values[count - 1]);
            }
            fflush(file);
            count = 0;
        }

        void Close()
        {
            if (!file) return;
            Flush();
            fclose(file);
            file = nullptr;
            total = 0;
        }
    };

    BattleProfile battleProfile;
}

bool SetBattleTickRecording(bool enabled)
{
    if (!enabled) {
        battleProfile.Close();
        return false;
    }
    if (battleProfile.file) return true;
    if (!g_MatrixMap) return false;

    wchar_t path[MAX_PATH];
    if (SHGetFolderPathW(nullptr, CSIDL_PERSONAL, nullptr, SHGFP_TYPE_CURRENT, path) != S_OK ||
        wcscat_s(path,L"\\SpaceRangersHD")) return false;
    CreateDirectoryW(path,nullptr);
    if (wcscat_s(path,L"\\PB_Ticks.tsv")) return false;
    battleProfile.OpenPath(path,g_MatrixMap->MapName().Get());
    if (!battleProfile.file) return false;
    fwprintf(battleProfile.file,L"recording sim_ms=%d width=%d height=%d regions=%d\n",
        g_MatrixMap->GetTime(),g_MatrixMap->m_Size.x,g_MatrixMap->m_Size.y,g_MatrixMap->m_RN.m_RegionCnt);
    fflush(battleProfile.file);
    return true;
}

long long BattleTickBegin()
{
    return battleProfile.file ? BattleProfile::Now() : 0;
}

void BattleTickEnd(long long started)
{
    if (!started) return;
    for (size_t phase = 0; phase < BattleProfile::phaseCount; ++phase)
    {
        battleProfile.phaseSamples[phase][battleProfile.count] = battleProfile.phaseTicks[phase] * battleProfile.ticksToMs;
        battleProfile.phaseTicks[phase] = 0;
    }
    battleProfile.samples[battleProfile.count++] = (BattleProfile::Now() - started) * battleProfile.ticksToMs;
    if (battleProfile.count == _countof(battleProfile.samples)) battleProfile.Flush();
}

void BattlePhaseEnd(EBattlePhase phase, long long started)
{
    battleProfile.phaseTicks[static_cast<size_t>(phase)] += BattleProfile::Now() - started;
}

namespace
{
    FILE *navFile = nullptr;
    char navFilePath[MAX_PATH]{};
    char navBuffer[64 * 1024];
    unsigned navRows = 0;

    void CloseNavigationTrace()
    {
        if (!navFile) return;
        fclose(navFile);
        navFile = nullptr;
    }

    bool OpenNavigationTrace(const wchar *requested = nullptr)
    {
        if (requested)
        {
            navFile = _wfopen(requested, L"ab");
            strcpy_s(navFilePath, "PB_NAV_LOG");
        }
        else
        {
            char documents[MAX_PATH]{};
            if (SHGetFolderPathA(nullptr, CSIDL_PERSONAL, nullptr, SHGFP_TYPE_CURRENT, documents) != S_OK)
                return false;
            const int length = sprintf_s(navFilePath, "%s\\SpaceRangersHD", documents);
            if (length <= 0) return false;
            CreateDirectoryA(navFilePath, nullptr);
            if (strcat_s(navFilePath, "\\PB_Navigation.tsv")) return false;
            navFile = fopen(navFilePath, "ab");
        }
        if (!navFile) return false;
        setvbuf(navFile, navBuffer, _IOFBF, sizeof(navBuffer));
        navRows = 0;
        fputs("\n# MatrixGame PB navigation: time_ms\tevent\tkey=value...\tprofile=ground-recovery-dodge-yield\n", navFile);
        fflush(navFile);
        return true;
    }
}

bool NavigationTraceActive()
{
    return navFile != nullptr;
}

bool ToggleNavigationTrace()
{
    if (navFile) { CloseNavigationTrace(); return false; }
    return OpenNavigationTrace();
}

FILE *BeginNavigationTraceRow(int gameTime, const char *event)
{
    if (navFile) fprintf(navFile, "%d\t%s", gameTime, event);
    return navFile;
}

void EndNavigationTraceRow()
{
    fputc('\n', navFile);
    if ((++navRows & 255) == 0) fflush(navFile);
}

static std::wstring HostedMapPath(const wchar *path, const CWStr &mods, const std::wstring &root)
{
    std::wstring requested(path);
    std::replace(requested.begin(), requested.end(), L'/', L'\\');
    // Keep the initial pair of separators in UNC paths.
    for (size_t i = 1; i < requested.size();)
    {
        if (i > 1 && requested[i] == L'\\' && requested[i - 1] == L'\\')
            requested.erase(i, 1);
        else
            ++i;
    }

    const auto fileExists = [](const std::wstring &name) {
        const DWORD attributes = GetFileAttributesW(name.c_str());
        return attributes != INVALID_FILE_ATTRIBUTES && !(attributes & FILE_ATTRIBUTE_DIRECTORY);
    };
    const bool isAbsolute = !requested.empty() && (requested[0] == L'\\' ||
        (requested.size() >= 2 && requested[1] == L':'));
    if (isAbsolute) return requested;

    if (fileExists(root + requested)) return root + requested;
    if (fileExists(requested))
    {
        wchar absolute[MAX_PATH];
        const DWORD length = GetFullPathNameW(requested.c_str(), _countof(absolute), absolute, nullptr);
        if (length > 0 && length < _countof(absolute)) return absolute;
    }

    const wchar legacyPrefix[] = L"Matrix\\Map\\";
    const size_t prefixLength = _countof(legacyPrefix) - 1;
    if (_wcsnicmp(requested.c_str(), legacyPrefix, prefixLength) == 0)
    {
        const std::wstring tail = requested.substr(prefixLength);
        if (_wcsnicmp(tail.c_str(), L"Mods\\", 5) == 0 && fileExists(root + tail))
            return root + tail;

        // Some launchers pass only the filename for maps registered by mods.
        // Preserve packaged stock maps before checking any active mod.
        CWStr packed(g_CacheHeap);
        if (!tail.empty() && tail.find(L'\\') == std::wstring::npos &&
            !CFile::FileExist(packed, requested.c_str()))
        {
            for (int i = mods.IsEmpty() ? -1 : mods.GetCountPar(L",") - 1; i >= 0; --i)
            {
                const CWStr mod = mods.GetStrPar(i, L",").Trim();
                if (mod.IsEmpty()) continue;
                const std::wstring fromMod = root + L"Mods\\" + mod.Get() + L"\\DATA\\Maps\\" + tail;
                if (fileExists(fromMod)) return fromMod;
            }
        }
    }
    // The storage loader also reads the vanilla map namespace in robots.pkg.
    return requested;
}


namespace
{
    FILE *startupTraceFile;
    ULONGLONG startupTraceStart;
}

void CloseBattleStartupTrace()
{
    if (!startupTraceFile) return;
    fclose(startupTraceFile);
    startupTraceFile = nullptr;
}

void StartBattleStartupTrace(const wchar_t *map, const wchar_t *logPath)
{
    CloseBattleStartupTrace();
    wchar_t path[MAX_PATH];
    if (!logPath)
    {
        wchar_t documents[MAX_PATH];
        if (SHGetFolderPathW(nullptr, CSIDL_PERSONAL, nullptr, SHGFP_TYPE_CURRENT, documents) != S_OK) return;
        if (swprintf_s(path, L"%ls\\SpaceRangersHD", documents) < 0) return;
        CreateDirectoryW(path, nullptr);
        if (wcscat_s(path, L"\\PB_BattleStartup.log")) return;
        logPath = path;
    }
    startupTraceFile = _wfopen(logPath, L"a, ccs=UTF-8");
    if (!startupTraceFile) return;
    startupTraceStart = GetTickCount64();
    SYSTEMTIME now{};
    GetLocalTime(&now);
    fwprintf(startupTraceFile, L"\n%02u:%02u:%02u.%03u pid=%lu map=%ls\n",
        unsigned(now.wHour), unsigned(now.wMinute), unsigned(now.wSecond),
        unsigned(now.wMilliseconds), GetCurrentProcessId(), map ? map : L"(default)");
    TraceBattleStartup(L"run.enter");
}

void TraceBattleStartup(const wchar_t *stage, HRESULT result)
{
    if (!startupTraceFile) return;
    fwprintf(startupTraceFile, L"%llu\t%ls\t%08lX\n",
        GetTickCount64() - startupTraceStart, stage, DWORD(result));
    fflush(startupTraceFile);
}

void TraceBattleStartupProgress(unsigned changes, unsigned callbacks, LONGLONG ticks)
{
    if (!startupTraceFile) return;

    LARGE_INTEGER frequency{};
    if (!QueryPerformanceFrequency(&frequency) || frequency.QuadPart <= 0) return;
    const double ms = 1000.0 * double(ticks) / double(frequency.QuadPart);
    fwprintf(startupTraceFile, L"# progress changes=%u callbacks=%u callback_ms=%.3f\n", changes, callbacks, ms);
    fflush(startupTraceFile);
}

static FILE *OpenBattleLoadLog()
{
    wchar documents[MAX_PATH];
    if (SHGetFolderPathW(nullptr, CSIDL_PERSONAL, nullptr, SHGFP_TYPE_CURRENT, documents) != S_OK) return nullptr;
    const std::wstring directory = std::wstring(documents) + L"\\SpaceRangersHD";
    CreateDirectoryW(directory.c_str(), nullptr);
    FILE *log = nullptr;
    _wfopen_s(&log, (directory + L"\\PB_Load.log").c_str(), L"a, ccs=UTF-8");
    return log;
}

static std::wstring missingAssetMap;
static std::set<std::wstring> missingAssetPaths;
static bool missingAssetMessageRussian;
static int missingAssetNoticeUntil;

void ReportMissingBattleAsset(const wchar_t *kind, const wchar_t *path, const wchar_t *replacement)
{
    std::wstring key(path);
    for (auto &character : key)
        character = character == L'/' ? L'\\' : wchar_t(towlower(character));
    if (!missingAssetPaths.insert(key).second) return;

    if (FILE *log = OpenBattleLoadLog())
    {
        SYSTEMTIME time;
        GetLocalTime(&time);
        fwprintf(log, L"%04u-%02u-%02u %02u:%02u:%02u map=%ls missing %ls=%ls replacement=%ls\n",
                 unsigned(time.wYear), unsigned(time.wMonth), unsigned(time.wDay),
                 unsigned(time.wHour), unsigned(time.wMinute), unsigned(time.wSecond),
                 missingAssetMap.c_str(), kind, path, replacement);
        fclose(log);
    }

    if (g_MatrixMap)
        missingAssetNoticeUntil = g_MatrixMap->GetTime() + 12000;
}

bool ReadMissingBattleAssetNotice(CWStr &message)
{
    if (missingAssetPaths.empty() || !g_MatrixMap || g_MatrixMap->GetTime() >= missingAssetNoticeUntil)
        return false;
    message = missingAssetMessageRussian
        ? L"\u041D\u0435 \u043D\u0430\u0439\u0434\u0435\u043D\u043E \u0440\u0435\u0441\u0443\u0440\u0441\u043E\u0432 \u043A\u0430\u0440\u0442\u044B: "
        : L"Missing map assets: ";
    message.Add(int(missingAssetPaths.size())).Add(L" (PB_Load.log)");
    return true;
}

CWStr ResolveBattleTexture(const CWStr &name, bool optional)
{
    if (name.IsEmpty() || name == MissingAssetTexture) return name;
    auto *cached = g_Cache->Find(cc_TextureManaged, name.Get());
    if (cached && cached->IsLoaded()) return name;
    const CWStr path = name.GetStrPar(0, L"?");
    CWStr resolved(g_CacheHeap);
    if (CFile::FileExist(resolved, path.Get(), CacheExtsTex, false)) return name;
    ReportMissingBattleAsset(L"texture", path.Get(), optional ? L"omitted" : L"purple-black checkerboard");
    return CWStr(optional ? L"" : MissingAssetTexture, g_CacheHeap);
}

void LogBattleError(const wchar *requestedMap, CException &error)
{
    if (FILE *log = OpenBattleLoadLog())
    {
        SYSTEMTIME time;
        GetLocalTime(&time);
        wchar cwd[MAX_PATH] = {};
        GetCurrentDirectoryW(_countof(cwd), cwd);
        fwprintf(log, L"%04u-%02u-%02u %02u:%02u:%02u cwd=%ls map=%ls error=%ls\n",
                 unsigned(time.wYear), unsigned(time.wMonth), unsigned(time.wDay),
                 unsigned(time.wHour), unsigned(time.wMinute), unsigned(time.wSecond),
                 cwd, requestedMap, error.Info().Get());
        fclose(log);
    }
}

static void LoadBattleStorage(CStorage &storage, const wchar *fileName)
{
    if (!storage.Load(fileName)) ERROR_S2(L"Invalid battle storage: ", fileName);
}

using ReadSolarBattleOption = int (__cdecl *)(int);

static ReadSolarBattleOption GetSolarBattleOptionReader()
{
    const HMODULE solar = GetModuleHandleW(L"SolEngine.XenoPlugin.dll");
    return solar ? reinterpret_cast<ReadSolarBattleOption>(GetProcAddress(solar, "SolPBUserOptionV1")) : nullptr;
}

static void ApplySolarArmyColor(CMatrixMap &map)
{
    if (!map.m_BattleCoalition || map.PlayerSideId() != DEFAULT_BATTLE_PLAYER_SIDE ||
        map.m_AuthoredPlayerColor) return;
    constexpr int armyColorIndex = 10;
    const auto read = GetSolarBattleOptionReader();
    if (!read) return;
    const int color = read(armyColorIndex);
    if (color <= 0 || color > 0xFFFFFF) return;
    const auto tooClose = [color](DWORD other) {
        const float red = GetColorR(color) - GetColorR(other);
        const float green = GetColorG(color) - GetColorG(other);
        const float blue = GetColorB(color) - GetColorB(other);
        constexpr float separation = 72.f / 255.f;
        return red * red + green * green + blue * blue < separation * separation;
    };
    auto *player = map.GetPlayerSide();
    if (!player) return;
    for (int i = 0; i < map.m_SideCnt; ++i)
    {
        const auto &side = map.m_Side[i];
        if (&side != player && (tooClose(side.m_Color) || tooClose(side.m_ColorMM))) return;
    }
    player->m_Color = color;
    player->m_ColorMM = color;
}

static void ApplySolarBattleOptions(CBlockPar &data)
{
    const auto read = GetSolarBattleOptionReader();
    if (!read) return;

    // The host returns -1 for an unset option, preserving existing DAT defaults.
    CBlockPar *config = data.BlockGet(L"Config");
    const int saveDesigns = read(1), autoBoom = read(2);
    const int detachableParts = read(11);
    const int factionStrategies = read(12);
    if (factionStrategies >= 0)
        config->ParSetAdd(L"FactionStrategies", factionStrategies == 1 ? L"1" : L"0");
    if (detachableParts >= 0)
        config->ParSetAdd(L"DetachableRobotParts", detachableParts == 1 ? L"1" : L"0");
    if (saveDesigns >= 0) config->ParSetAdd(L"MaxDesignsToSave", saveDesigns == 1 ? L"10" : L"0");
    if (autoBoom >= 0) config->ParSetAdd(L"PlayerRobotsAutoBoom", autoBoom == 1 ? L"1" : L"0");
    const wchar_t *toggleKeys[] = {
        L"TextureQuality", L"ReflectiveWater", L"SoftShadows", L"FairanGraphics", L"FillLighting", L"ImprovedAI", L"WarFog"
    };
    for (int i = 0; i < _countof(toggleKeys); ++i)
    {
        const int enabled = read(3 + i);
        if (enabled >= 0)
            config->ParSetAdd(toggleKeys[i], enabled == 1 ? L"1" : L"0");
    }
    const int firstPerson = read(0);
    if (firstPerson >= 0) config->ParSetAdd(L"FirstPersonView", firstPerson == 1 ? L"1" : L"0");
}

static void ApplyFairanGraphics(CBlockPar &data, CHeap *heap)
{
    if (data.BlockGet(L"Config")->ParGetNE(L"FairanGraphics").GetInt() != 1) return;

    constexpr wchar_t directory[] =
        L"Mods\\PlanetaryBattles\\PBFairanGraphics\\Matrix\\Textures\\";
    const auto asset = [heap](const wchar_t *directory, const wchar_t *name) {
        CWStr texture(directory, heap);
        texture += name;
        CWStr path(heap);
        if (!CFile::FileExist(path, (texture + L".dds").Get())) texture.Clear();
        return texture;
    };
    const CWStr billboards = CWStr(directory, heap) + L"Billboard\\intense\\";
    const CWStr water = CWStr(directory, heap) + L"Water\\";
    struct Alias { const wchar_t *key; const wchar_t *name; };
    constexpr Alias effects[] = {
        {L"GlowBeam", L"GlowBeam0"}, {L"GlowBeamEnd", L"GlowBeamEnd0"},
        {L"Laser", L"laser"}, {L"Laserend", L"laserend"},
        {L"Plasma1", L"plasma1"}, {L"Plasma2", L"plasma2"},
        {L"Pointlight", L"Pointlight_inv"},
    };
    auto *textures = data.BlockGet(PAR_SOURCE_BILLBOARDS)->BlockGet(PAR_SOURCE_BILLBOARDS_TEXTURES);
    for (const auto &alias : effects)
    {
        const CWStr name = asset(billboards, alias.name);
        if (!name.IsEmpty()) textures->ParSetAdd(alias.key, (CWStr(L"1,", heap) + name).Get());
    }

    constexpr Alias waters[] = {{L"water_blue", L"1"}, {L"water_purple", L"1purple"}};
    auto *waterProfiles = data.BlockGet(PAR_SOURCE_WATER);
    for (const auto &alias : waters)
    {
        auto *profile = waterProfiles->BlockGetNE(alias.key);
        if (!profile) continue;
        const CWStr name = asset(water, alias.name);
        if (!name.IsEmpty()) profile->ParSetAdd(PAR_SOURCE_WATER_WATER, name.Get());
    }
}

void MatrixGameInit(HINSTANCE inst,HWND wnd,wchar * map,SRobotsSettings * set,wchar * lang,wchar * txt_start,wchar * txt_win,wchar * txt_loss, wchar *planet, bool playtest) try
{
    missingAssetMap = map ? map : L"<configured default>";
    missingAssetPaths.clear();
    missingAssetNoticeUntil = 0;
    missingAssetMessageRussian = !lang || !*lang || !_wcsicmp(lang, L"Rus");
    CloseNavigationTrace();
    wchar navPath[MAX_PATH];
    const DWORD navPathLength = GetEnvironmentVariableW(L"PB_NAV_LOG", navPath, _countof(navPath));
    if (navPathLength && navPathLength < _countof(navPath)) OpenNavigationTrace(navPath);
    battleProfile.Open(map);
    static_init();

    DTRACE();

    g_MatrixHeap = HNew(NULL) CHeap;

    CFile::AddPackFile(L"DATA\\robots.pkg", NULL);
    CFile::OpenPackFiles();

    const CWStr mods = PBModConfig::ReadList(g_MatrixHeap);

    CLoadProgress   lp;
    g_LoadProgress = &lp;
DCP();

    CStorage    stor_cfg(g_MatrixHeap);
    bool        stor_cfg_present = false;
    CWStr       stor_cfg_name(g_MatrixHeap);
    CWStr conf_file(FILE_CONFIGURATION_LOCATION, g_MatrixHeap);
    if (lang && *lang) conf_file.Add(lang).Add(L"\\");
    conf_file.Add(FILE_CONFIGURATION);
    if (CFile::FileExist(stor_cfg_name, conf_file.Get()))
    {
        LoadBattleStorage(stor_cfg, stor_cfg_name.Get());
        stor_cfg_present = true;
    }


	g_MatrixData = HNew(g_MatrixHeap) CBlockPar(1, g_MatrixHeap);
    if (stor_cfg_present)
    {
        stor_cfg.RestoreBlockPar(L"da", *g_MatrixData);
		//stor_cfg.RestoreBlockPar(L"if", *g_MatrixData);
        //g_MatrixData->SaveInTextFile(L"bbb.txt");

        if (CFile::FileExist(stor_cfg_name, L"cfg\\robots\\cfg.txt"))
        {
            CBlockPar *bpc = g_MatrixData->BlockGet(L"Config");
            bpc->LoadFromTextFile(L"cfg\\robots\\cfg.txt");


        }

    } else
    {
        g_MatrixData->LoadFromTextFile(L"cfg\\robots\\data.txt");
    }


    PBModConfig::Apply(*g_MatrixData, mods, lang, L"data.txt", g_MatrixHeap);
    ApplySolarBattleOptions(*g_MatrixData);
    ApplyFairanGraphics(*g_MatrixData, g_MatrixHeap);

    {
        CBlockPar *repl = g_MatrixData->BlockGetAdd(PAR_REPLACE);

        // init menu replaces

        CBlockPar *rr = g_MatrixData->BlockGet(IF_LABELS_BLOCKPAR)->BlockGet(L"Replaces");
        int cnt = rr->ParCount();
        for (int i=0;i<cnt;++i)
        {
            repl->ParAdd(rr->ParGetName(i), rr->ParGet(i));
        }


        if (txt_start)
        {
            if (txt_start[0] >= '1' && txt_start[0] <= '6')
            {

                repl->ParSetAdd(PAR_REPLACE_BEGIN_ICON_RACE, CWStr(txt_start,1,g_MatrixHeap));
                repl->ParSetAdd(PAR_REPLACE_DIFFICULTY, CWStr(txt_start+1,2,g_MatrixHeap));
                repl->ParSetAdd(PAR_REPLACE_BEGIN_TEXT, txt_start + 3);
            } else
            {
                repl->ParSetAdd(PAR_REPLACE_BEGIN_ICON_RACE, L"1");
                repl->ParSetAdd(PAR_REPLACE_BEGIN_TEXT, txt_start);
            }

            
        } else
        {
            repl->ParSetAdd(PAR_REPLACE_BEGIN_ICON_RACE, L"1");
            repl->ParSetAdd(PAR_REPLACE_BEGIN_TEXT, L"Go! Go! Go!");
        }

        if (txt_win)
        {
            repl->ParSetAdd(PAR_REPLACE_END_TEXT_WIN, txt_win);

        } else
        {
            repl->ParSetAdd(PAR_REPLACE_END_TEXT_WIN, L"Good job man :)");
        }
        if (txt_loss)
        {
            repl->ParSetAdd(PAR_REPLACE_END_TEXT_LOOSE, txt_loss);
        } else
        {
            repl->ParSetAdd(PAR_REPLACE_END_TEXT_LOOSE, L"Sux :(");
        }
        if (planet)
        {
            repl->ParSetAdd(PAR_REPLACE_END_TEXT_PLANET, planet);
        } else
        {
            repl->ParSetAdd(PAR_REPLACE_END_TEXT_PLANET, L"Luna");
        }
    }
    


DCP();

	CacheInit();
    g_BattleAssets = HNew(g_MatrixHeap) CBlockPar(true, g_MatrixHeap);
    PBModConfig::Apply(*g_BattleAssets, mods, lang, L"cache.txt", g_MatrixHeap);
DCP();


    /*if (g_RangersInterface)
    {
        // run from rangers
        // do not set fullscreen
        g_MatrixData->BlockGet(L"Config")->ParSet(L"FullScreen", L"0");
    }*/
	
#ifdef _DEBUG
	g_MatrixData->BlockGet(L"Config")->SaveInTextFile(L"g_ConfigDump.txt");
#endif

    CStorage stor(g_CacheHeap);
DCP();

    CWStr mapname(g_CacheHeap);

    if(map) {
		if (wcschr(map, L'\\') == NULL && wcschr(map, L'/') == NULL) {
			mapname.Set(L"Matrix\\Map\\");
			mapname.Add(map);
		} else {
			mapname.Set(map);
		}
    } else {
        mapname = g_MatrixData->BlockGet(L"Config")->Par(L"Map");
    }

    if (set)
    {
        wchar host[MAX_PATH];
        const DWORD length = GetModuleFileNameW(nullptr, host, _countof(host));
        if (length > 0 && length < _countof(host))
        {
            std::wstring root(host, length);
            const size_t separator = root.find_last_of(L"\\\\/");
            if (separator != std::wstring::npos)
            {
                root.resize(separator + 1);
                mapname = HostedMapPath(mapname.Get(), mods, root).c_str();
            }
        }
    }
    missingAssetMap = mapname.Get();
    TraceBattleStartup(L"map.read");
    LoadBattleStorage(stor, mapname.Get());
    TraceBattleStartup(L"map.read.done");

    if (playtest)
    {
        g_MatrixData->BlockGet(L"Config")->ParSetAdd(L"FullScreen", L"0");
        if (EditorCapturePending())
            g_MatrixData->BlockGet(L"Config")->ParSetAdd(L"Resolution", L"1280,720");
    }

    TraceBattleStartup(L"device.init");
	if (set) L3GInitAsDLL(inst,*g_MatrixData->BlockGet(L"Config"),L"MatrixGame",L"Matrix Game",wnd, set->FDirect3D, set->FD3DDevice);
	else L3GInitAsEXE(inst,*g_MatrixData->BlockGet(L"Config"),L"MatrixGame",L"Matrix Game");
    TraceBattleStartup(L"device.init.done");
	

    if (set)
    {
        g_ScreenX = set->m_ResolutionX;
        g_ScreenY = set->m_ResolutionY;
    }

    g_Render = HNew(g_MatrixHeap) CRenderPipeline;   // prepare pipelines

	ShowWindow(g_Wnd, SW_SHOWNORMAL);
	UpdateWindow(g_Wnd);



DCP();

    g_Config.SetDefaults();
    g_Config.ReadParams();
    g_Sampler.ApplySettings(set);
    if (set)
	{
		g_Config.ApplySettings(set);
	}


DCP();
	

	g_MatrixMap =  HNew(g_MatrixHeap) CMatrixMapLogic;

DCP();
    g_MatrixMap->LoadSide(*g_MatrixData->BlockGet(L"Side"), stor, mapname);
    ApplySolarArmyColor(*g_MatrixMap);
    g_IFaceList = HNew(g_MatrixHeap) CIFaceList;
    int arsenalParts=0;
    auto *names=stor.GetBuf(L"properties",L"Name",ST_WCHAR);
    auto *values=stor.GetBuf(L"properties",L"Value",ST_WCHAR);
    if (names && values)
    {
        const int row=names->FindAsWStr(L"PBArsenalParts");
        if (row>=0 && DWORD(row)<values->GetArraysCount()) arsenalParts=values->GetAsWStr(row).GetInt();
    }
    g_MatrixMap->m_RegeneratorEnabled=g_Config.m_RegeneratorDefined &&
        (g_Config.m_RegeneratorDefault || (arsenalParts&1));
    g_MatrixMap->m_ArsenalHullEnabled=g_Config.m_ArsenalHullDefined &&
        (g_Config.m_ArsenalHullDefault || (arsenalParts&2));
    g_MatrixMap->RobotPreload();
	
    TraceBattleStartup(L"map.prepare");
    if (0 > g_MatrixMap->PrepareMap(stor, mapname))
    {
        ERROR_S(L"Unable to load map. Error happens.");
    }

    TraceBattleStartup(L"map.prepare.done");
    CWStr mn(g_MatrixMap->MapName(), g_MatrixHeap);
    mn.LowerCase();
    if (mn.Find(L"demo") >= 0)
    {
        SETFLAG(g_MatrixMap->m_Flags, MMFLAG_AUTOMATIC_MODE|MMFLAG_FLYCAM|MMFLAG_FULLAUTO);
    }

    g_MatrixMap->CalcCannonPlace();
    SSpecialBot::LoadAIRobotType(*g_MatrixData->BlockGet(L"AIRobotType"));


    g_LoadProgress->SetCurLP(LP_PREPARININTERFACE);
    g_LoadProgress->InitCurLP(701);


    CBlockPar bpi(1, g_CacheHeap);
    if (stor_cfg_present)
    {
        stor_cfg.RestoreBlockPar(L"if", bpi);
    } else
    {
        bpi.LoadFromTextFile(IF_PATH);



	//CStorage stor(g_CacheHeap);
    //stor.StoreBlockPar(L"if", bpi);
    //stor.StoreBlockPar(L"da", *g_MatrixData);
    //stor.Save(FILE_CONFIGURATION, true);
    }
    PBModConfig::Apply(bpi, mods, lang, L"iface.txt", g_MatrixHeap);


    g_ConfigHistory = HNew(g_MatrixHeap) CHistory;
    CInterface *pInterface = NULL;

    g_LoadProgress->SetCurLPPos(10);

    CMatrixHint::PreloadBitmaps();

    bool iface_save = false;

    g_PopupHead = (SMenuItemText*)HAlloc(sizeof(SMenuItemText)*MENU_HEAD_ITEMS, g_MatrixHeap);
    for(int i = 0; i < MENU_HEAD_ITEMS; i++){
        g_PopupHead[i].SMenuItemText::SMenuItemText(g_MatrixHeap);
    }

    g_PopupHull = (SMenuItemText*)HAlloc(sizeof(SMenuItemText)*MENU_HULL_ITEMS, g_MatrixHeap);
    for(int i = 0; i < MENU_HULL_ITEMS; i++){
        g_PopupHull[i].SMenuItemText::SMenuItemText(g_MatrixHeap);
    }

    g_PopupWeaponNormal = (SMenuItemText*)HAlloc(sizeof(SMenuItemText)*MENU_WEAPONNORM_ITEMS, g_MatrixHeap);
    for(int i = 0; i < MENU_WEAPONNORM_ITEMS; i++){
        g_PopupWeaponNormal[i].SMenuItemText::SMenuItemText(g_MatrixHeap);
    }

    g_PopupWeaponExtern = (SMenuItemText*)HAlloc(sizeof(SMenuItemText)*MENU_WEAPONEXTERN_ITEMS, g_MatrixHeap);
    for(int i = 0; i < MENU_WEAPONEXTERN_ITEMS; i++){
        g_PopupWeaponExtern[i].SMenuItemText::SMenuItemText(g_MatrixHeap);
    }

    g_PopupChassis = (SMenuItemText*)HAlloc(sizeof(SMenuItemText)*MENU_CHASSIS_ITEMS, g_MatrixHeap);
    for(int i = 0; i < MENU_CHASSIS_ITEMS; i++){
        g_PopupChassis[i].SMenuItemText::SMenuItemText(g_MatrixHeap);
    }
    
    CIFaceMenu::m_MenuGraphics = HNew(g_MatrixHeap) CInterface;

    g_PopupMenu = HNew(g_MatrixHeap) CIFaceMenu;

    pInterface = HNew(g_MatrixHeap) CInterface;
	iface_save |= pInterface->Load(bpi, IF_TOP);
	LIST_ADD(pInterface, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);

    g_LoadProgress->SetCurLPPos(100);

    pInterface = HNew(g_MatrixHeap) CInterface;
	iface_save |= pInterface->Load(bpi, IF_MINI_MAP);
	LIST_ADD(pInterface, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);

    g_LoadProgress->SetCurLPPos(200);

    pInterface = HNew(g_MatrixHeap) CInterface;
	iface_save |= pInterface->Load(bpi, IF_RADAR);
	LIST_ADD(pInterface, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);

    g_LoadProgress->SetCurLPPos(300);

    pInterface = HNew(g_MatrixHeap) CInterface;
	iface_save |= pInterface->Load(bpi, IF_BASE);
	LIST_ADD(pInterface, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);
    
    g_IFaceList->m_BaseX = Float2Int(pInterface->m_xPos);
    g_IFaceList->m_BaseY = Float2Int(pInterface->m_yPos);
    g_LoadProgress->SetCurLPPos(400);

    pInterface = HNew(g_MatrixHeap) CInterface;
	iface_save |= pInterface->Load(bpi, IF_MAIN);
    g_IFaceList->SetMainPos(pInterface->m_xPos, pInterface->m_yPos);
	LIST_ADD(pInterface, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);

    g_LoadProgress->SetCurLPPos(500);

    pInterface = HNew(g_MatrixHeap) CInterface;
	iface_save |= pInterface->Load(bpi, IF_HINTS);
	LIST_ADD(pInterface, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);
    g_IFaceList->m_Hints = pInterface;

    g_LoadProgress->SetCurLPPos(600);

    iface_save |= CIFaceMenu::LoadMenuGraphics(bpi);
	//LIST_ADD(CIFaceMenu::m_MenuGraphics, g_IFaceList->m_First, g_IFaceList->m_Last, m_PrevInterface, m_NextInterface);

    g_IFaceList->ConstructorButtonsInit();

    g_LoadProgress->SetCurLPPos(700);

    g_PopupWeaponExtern[0].text = g_MatrixData->BlockGet(IF_LABELS_BLOCKPAR)->BlockGet(L"Base")->ParGet(L"none");
    g_PopupWeaponNormal[0].text = g_MatrixData->BlockGet(IF_LABELS_BLOCKPAR)->BlockGet(L"Base")->ParGet(L"none");
    g_PopupHead[0].text = g_MatrixData->BlockGet(IF_LABELS_BLOCKPAR)->BlockGet(L"Base")->ParGet(L"none");
    g_PopupHead[RUK_HEAD_REGENERATOR].text=g_Config.m_Labels[HE5_CHAR];
    g_PopupHull[MENU_HULL_ITEMS-1].text=g_Config.m_Labels[HU7_CHAR];


    g_LoadProgress->Finish();

    if(g_RangersInterface)
    {
        TraceBattleStartup(L"transition.build");
        g_MatrixMap->m_Transition.BuildTexture();
        TraceBattleStartup(L"transition.build.done");
		//g_D3DD->Reset(&g_D3Dpp);
        TraceBattleStartup(L"host.begin");
        g_RangersInterface->m_Begin();
        TraceBattleStartup(L"host.begin.done");
    }

    if (set) set->ApplyVideoParams();
    else
    {
        TraceBattleStartup(L"device.reset");
        const HRESULT result = g_D3DD->Reset(&g_D3Dpp);
        TraceBattleStartup(L"device.reset.done", result);
        if (FAILED(result))
        {
            ReportRenderFailure(L"reset standalone battle device", result);
            ERROR_S(L"Direct3D 9 device reset failed before creating battle resources.");
        }
    }

	/*IDirect3DSurface9 * surf;
	g_D3DD->GetRenderTarget(0,&surf);
	if (!(surf==NULL)) g_D3DD->ColorFill(surf, NULL, 0);
	surf->Release();*/

    TraceBattleStartup(L"transition.present");
    g_MatrixMap->m_Transition.RenderToPrimaryScreen();
    TraceBattleStartup(L"transition.present.done");

    CMatrixEffect::InitEffects(*g_MatrixData);
    TraceBattleStartup(L"resources.create");
    g_MatrixMap->CreatePoolDefaultResources(true);
    TraceBattleStartup(L"resources.create.done");
    g_MatrixMap->InitObjectsLights();

    g_MatrixMap->GetPlayerSide()->Select(BUILDING, g_MatrixMap->GetPlayerSide()->m_ActiveObject);
    g_MatrixMap->m_Cursor.Select(CURSOR_ARROW);

    if (!FLAG(g_MatrixMap->m_Flags, MMFLAG_FULLAUTO)) g_MatrixMap->EnterDialogMode(TEMPLATE_DIALOG_BEGIN);
    StartRenderProfileFromEnvironment(map);
    TraceBattleStartup(L"init.done");

    // this code can be safely removed from release : RELEASE_OFF

    //if (iface_save) bpi.SaveInTextFile(IF_PATH, true);
}
catch (CException *error)
{
    LogBattleError(map ? map : L"<configured default>", *error);
    throw;
}

void SRobotsSettings::ApplyVideoParams(void)
{
    DTRACE();
    
    int bpp;
	D3DDISPLAYMODE d3ddm;

	D3DDEVICE_CREATION_PARAMETERS params;
	g_D3DD->GetCreationParameters(  &params );
	//ASSERT_DX(g_D3D->GetAdapterDisplayMode(D3DADAPTER_DEFAULT,&d3ddm));
	ASSERT_DX(g_D3D->GetAdapterDisplayMode(params.AdapterOrdinal,&d3ddm));

    if (d3ddm.Format == D3DFMT_X8R8G8B8 || d3ddm.Format == D3DFMT_A8R8G8B8)
    {
        d3ddm.Format=D3DFMT_A8R8G8B8;
        bpp = 32;
    } else
    {
        bpp = 16;
    }

    bool change_refresh_rate = m_RefreshRate != 0 && m_RefreshRate != d3ddm.RefreshRate;
    int  refresh_rate_required = change_refresh_rate ? m_RefreshRate : 0;

	RECT rect;
    GetClientRect(g_Wnd, &rect);
	bool was_in_window_mode = (rect.right != d3ddm.Width || rect.bottom != d3ddm.Height);
	bool now_in_window_mode = was_in_window_mode && (bpp == m_BPP) && !change_refresh_rate;
	
	if (m_FSAASamples > 16) ERROR_S(L"Invalid multisample type");
	_D3DMULTISAMPLE_TYPE expectedMultiSampleType = (_D3DMULTISAMPLE_TYPE)m_FSAASamples;//(m_FSAASamples >> 24);	
	
	ZeroMemory( &g_D3Dpp, sizeof(g_D3Dpp) );

	if (now_in_window_mode){
		RESETFLAG(g_Flags, GFLAG_FULLSCREEN);
        g_D3Dpp.Windowed = TRUE;

        RECT r1,r2;
        GetWindowRect(g_Wnd, &r1);
        GetClientRect(g_Wnd, &r2);
        SetWindowPos(g_Wnd, NULL, 0,0, m_ResolutionX + (r1.right-r1.left-r2.right), m_ResolutionY+(r1.bottom-r1.top-r2.bottom), SWP_NOZORDER|SWP_NOOWNERZORDER|SWP_NOMOVE|SWP_NOACTIVATE);
	} else {
		SETFLAG(g_Flags, GFLAG_FULLSCREEN);
        g_D3Dpp.Windowed = FALSE;

        if (was_in_window_mode) {
            SetWindowLong(g_Wnd, GWL_STYLE, WS_POPUP|WS_VISIBLE);
            MoveWindow(g_Wnd, 0, 0, m_ResolutionX, m_ResolutionY, false);
        }
	}


		g_D3Dpp.SwapEffect = D3DSWAPEFFECT_DISCARD;
        g_D3Dpp.BackBufferFormat = (m_BPP==16)?D3DFMT_R5G6B5:D3DFMT_A8R8G8B8;
        g_D3Dpp.EnableAutoDepthStencil = TRUE;
		g_D3Dpp.AutoDepthStencilFormat = D3DFMT_D24S8;
		g_D3Dpp.PresentationInterval = m_VSync ? D3DPRESENT_INTERVAL_ONE : D3DPRESENT_INTERVAL_IMMEDIATE;
        g_D3Dpp.FullScreen_RefreshRateInHz = refresh_rate_required;
        g_D3Dpp.BackBufferWidth  = m_ResolutionX;
        g_D3Dpp.BackBufferHeight = m_ResolutionY;
        g_D3Dpp.Flags = D3DPRESENTFLAG_DISCARD_DEPTHSTENCIL;
        g_D3Dpp.hDeviceWindow = g_Wnd;		

		if (SUCCEEDED(g_D3D->CheckDeviceMultiSampleType(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, g_D3Dpp.BackBufferFormat,
			g_D3Dpp.Windowed, expectedMultiSampleType, NULL)))
		{
			g_D3Dpp.MultiSampleType = expectedMultiSampleType;			
		}

        SETFLAG(g_Flags, GFLAG_STENCILAVAILABLE);

        ReleaseRenderProfileGpuQueries();
        TraceBattleStartup(L"capture.release");
        ReleaseRenderPassCapture();
        TraceBattleStartup(L"capture.release.done");

        TraceBattleStartup(L"device.reset");
        const HRESULT resetResult = g_D3DD->Reset(&g_D3Dpp);
        TraceBattleStartup(L"device.reset.done", resetResult);
        if (D3D_OK != resetResult)
        {
            if (bpp == 16) g_D3Dpp.AutoDepthStencilFormat = D3DFMT_D16;
            else g_D3Dpp.AutoDepthStencilFormat = D3DFMT_D24X8;

            TraceBattleStartup(L"device.reset.retry");
            const HRESULT retryResult = g_D3DD->Reset(&g_D3Dpp);
            TraceBattleStartup(L"device.reset.retry.done", retryResult);
            if (D3D_OK != retryResult) ERROR_S(L"Sorry, unable to set this params.");
            RESETFLAG(g_Flags, GFLAG_STENCILAVAILABLE);
        }


	D3DVIEWPORT9 ViewPort;
	ZeroMemory(&ViewPort, sizeof(D3DVIEWPORT9));

    ViewPort.X      = 0;
	ViewPort.Y      = 0;
    ViewPort.Width  = m_ResolutionX;
	ViewPort.Height = m_ResolutionY;

	ViewPort.MinZ   = 0.0f;
	ViewPort.MaxZ   = 1.0f;

	
	ASSERT_DX(g_D3DD->SetViewport(&ViewPort));
   

	S3D_Default();

	g_D3DD->SetRenderState(D3DRS_MULTISAMPLEANTIALIAS, (g_D3Dpp.MultiSampleType != D3DMULTISAMPLE_NONE));

	D3DMATERIAL9 mtrl;
	ZeroMemory(&mtrl,sizeof(D3DMATERIAL9));
	mtrl.Diffuse.r = mtrl.Ambient.r = 1.0f;
	mtrl.Diffuse.g = mtrl.Ambient.g = 1.0f;
	mtrl.Diffuse.b = mtrl.Ambient.b = 1.0f;
	mtrl.Diffuse.a = mtrl.Ambient.a = 1.0f;
	mtrl.Specular.r = 0.5f;
	mtrl.Specular.g = 0.5f;
	mtrl.Specular.b = 0.5f;
	mtrl.Specular.a = 0.5f;
	g_D3DD->SetMaterial(&mtrl );
	g_D3DD->SetRenderState(D3DRS_SPECULARMATERIALSOURCE, D3DMCS_MATERIAL);

	D3DXVECTOR3 vecDir;
	D3DLIGHT9 light;
	ZeroMemory( &light, sizeof(D3DLIGHT9));
	light.Type = D3DLIGHT_DIRECTIONAL;//D3DLIGHT_POINT;//D3DLIGHT_DIRECTIONAL;
	light.Diffuse.r  = GetColorR(g_MatrixMap->m_LightMainColorObj);
	light.Diffuse.g  = GetColorG(g_MatrixMap->m_LightMainColorObj);
	light.Diffuse.b  = GetColorB(g_MatrixMap->m_LightMainColorObj);
	light.Ambient.r  = 0.0f;
	light.Ambient.g  = 0.0f;
	light.Ambient.b  = 0.0f;
	light.Specular.r = GetColorR(g_MatrixMap->m_LightMainColorObj);
	light.Specular.g = GetColorG(g_MatrixMap->m_LightMainColorObj);
	light.Specular.b = GetColorB(g_MatrixMap->m_LightMainColorObj);
	//light.Range       = 0;
	light.Direction	= g_MatrixMap->m_LightMain;
//	light.Direction=D3DXVECTOR3(250.0f,-50.0f,-250.0f);
//	D3DXVec3Normalize((D3DXVECTOR3 *)(&(light.Direction)),(D3DXVECTOR3 *)(&(light.Direction)));
	ASSERT_DX(g_D3DD->SetLight(0,&light));
	ASSERT_DX(g_D3DD->LightEnable(0,TRUE));

    battleProfile.MapReady(g_MatrixMap->m_Size.x, g_MatrixMap->m_Size.y, g_MatrixMap->m_RN.m_RegionCnt);
}
void MatrixGameDeinit(void)
{
    CloseRenderProfile();
    ResetRenderStateTrace();
    ResetRenderPassCapture();
    CloseBattleStartupTrace();
    battleProfile.Close();
    CloseNavigationTrace();
    DTRACE();

    SSpecialBot::ClearAIRobotType();

    g_Config.Clear();

    if (g_Render)
    {
        HDelete(CRenderPipeline, g_Render, g_MatrixHeap);
        g_Render = NULL;
    }

    CMatrixHint::ClearAll();
	
	if(g_MatrixMap) {
		ASSERT(g_MatrixHeap);

		HDelete(CMatrixMapLogic,g_MatrixMap,g_MatrixHeap);
		g_MatrixMap=NULL;
	}

    if(g_MatrixData){
        HDelete(CBlockPar,g_MatrixData,NULL);
        g_MatrixData = NULL;
    }

    CMatrixRobot::DestroyPneumaticData();

    if(g_IFaceList){
		ASSERT(g_MatrixHeap);
		HDelete(CIFaceList, g_IFaceList, g_MatrixHeap);
        g_IFaceList = NULL;
    }

    if(g_ConfigHistory){
		ASSERT(g_MatrixHeap);
		HDelete(CHistory, g_ConfigHistory, g_MatrixHeap);
        g_ConfigHistory = NULL;
    }
	
    if(CIFaceMenu::m_MenuGraphics){
        HDelete(CInterface, CIFaceMenu::m_MenuGraphics, g_MatrixHeap);
        CIFaceMenu::m_MenuGraphics = NULL;
    }

    if(g_PopupMenu){
        HDelete(CIFaceMenu, g_PopupMenu, g_MatrixHeap);
        g_PopupMenu = NULL;
    }
    
    if(g_PopupHead){
        for(int i = 0; i < MENU_HEAD_ITEMS; i++){
            g_PopupHead[i].text.CWStr::~CWStr(); 
        }
        
        HFree(g_PopupHead, g_MatrixHeap);
        g_PopupHead = NULL;
    }

    if(g_PopupHull){
        for(int i = 0; i < MENU_HULL_ITEMS; i++){
            g_PopupHull[i].text.CWStr::~CWStr();
        }
        
        HFree(g_PopupHull, g_MatrixHeap);
        g_PopupHull = NULL;
    }

    if(g_PopupWeaponNormal){
        for(int i = 0; i < MENU_WEAPONNORM_ITEMS; i++){
            g_PopupWeaponNormal[i].text.CWStr::~CWStr();
        }
        
        HFree(g_PopupWeaponNormal, g_MatrixHeap);
        g_PopupWeaponNormal = NULL;
    }

    if(g_PopupWeaponExtern){
        for(int i = 0; i < MENU_WEAPONEXTERN_ITEMS; i++){
            g_PopupWeaponExtern[i].text.CWStr::~CWStr();
        }
        
        HFree(g_PopupWeaponExtern, g_MatrixHeap);
        g_PopupWeaponExtern = NULL;
    }

    if(g_PopupChassis){
        for(int i = 0; i < MENU_CHASSIS_ITEMS; i++){
            g_PopupChassis[i].text.CWStr::~CWStr();
        }
        
        HFree(g_PopupChassis, g_MatrixHeap);
        g_PopupChassis = NULL;
    }

    if(g_Config.m_Labels){
        for(int i = 0;i < LABELS_LAST; i++){
            g_Config.m_Labels[i].CWStr::~CWStr();
        }
        HFree(g_Config.m_Labels, g_MatrixHeap);
        g_Config.m_Labels = NULL;
    }

    if(g_Config.m_Descriptions){
        for(int i = 0;i < DESCRIPTIONS_LAST; i++){
            g_Config.m_Descriptions[i].CWStr::~CWStr();
        }
        HFree(g_Config.m_Descriptions, g_MatrixHeap);
        g_Config.m_Descriptions = NULL;
    }

    CInstDraw::ClearAll();
  
    CFile::ReleasePackFiles();

    if (g_BattleAssets)
    {
        HDelete(CBlockPar, g_BattleAssets, g_MatrixHeap);
        g_BattleAssets = nullptr;
    }

    if(g_MatrixHeap) {
		HDelete(CHeap,g_MatrixHeap,NULL);
		g_MatrixHeap=NULL;
	}
}


LPCSTR PathToOutputFiles(LPSTR dest)
{
 ITEMIDLIST* pidl;
 static char lpPath[MAX_PATH];

 HRESULT hRes = SHGetSpecialFolderLocation( NULL, CSIDL_PERSONAL, &pidl );
 if (hRes==NOERROR) {
 SHGetPathFromIDList( pidl, lpPath );

 strcat(lpPath,"\\SpaceRangersHD");
 CreateDirectory(lpPath, NULL);
 strcat(lpPath,"\\");
 strcat(lpPath,dest);} else {strcpy(lpPath,"");}

 LPCSTR result;
 result=lpPath;

 //FILE * fp = fopen("1.log", "w+t");
 //fprintf(fp, "Direct3D=%s\n", result);
 //fclose(fp);

 return result;
}

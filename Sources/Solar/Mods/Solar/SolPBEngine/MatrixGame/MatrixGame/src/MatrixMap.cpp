// MatrixGame - SR2 Planetary battles engine
// Copyright (C) 2012, Elemental Games, Katauri Interactive, CHK-Games
// Licensed under GPLv2 or any later version
// Refer to the LICENSE file included

#include "stdafx.h"
#include "MatrixEditorCapture.hpp"
#include <windows.h>
#include "MatrixMap.hpp"
#include "MatrixFormationHud.hpp"
#include <array>
#include <cmath>
#include "MatrixMapStatic.hpp"
#include "MatrixObject.hpp"
#include "MatrixObjectBuilding.hpp"
#include "MatrixObjectCannon.hpp"
#include "MatrixRobot.hpp"
#include "MatrixRobotCollision.hpp"
#include "MatrixRenderPipeline.hpp"
#include "MatrixRenderProfile.hpp"
#include "MatrixFlyer.hpp"
#include "MatrixProgressBar.hpp"
#include "ShadowStencil.hpp"
#include "MatrixLoadProgress.hpp"
#include "MatrixTerSurface.hpp"
#include "MatrixSkinManager.hpp"
#include "MatrixSoundManager.hpp"
#include "Interface/MatrixHint.hpp"
#include "MatrixInstantDraw.hpp"

#include "Interface/CInterface.h"
#include "Logic/MatrixTactics.h"
#include "MatrixGameDll.hpp"
#include "MatrixSampleStateManager.hpp"


#define RENDER_PROJ_SHADOWS_IN_STENCIL_PASS

//Globals
////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////

CMatrixMap::CMatrixMap():CMain(),m_Console(),m_Camera(),m_CurFrame(0), m_IntersectFlagTracer(0), m_IntersectFlagFindObjects(0),
m_AllObjects(g_MatrixHeap,1024), m_RN(g_MatrixHeap), m_EffectsFirst(NULL), m_EffectsLast(NULL),
m_EffectsNextTakt(NULL), m_Flags(0), m_WaterName(g_MatrixHeap),m_SkyAngle(0), m_SkyDeltaAngle(0),
m_PrevTimeCheckStatus(-1500),m_Time(0),m_BeforeWinCount(0), m_PauseHint(NULL),m_DialogModeHints(g_MatrixHeap),m_DialogModeName(NULL),
m_BeforeWinLooseDialogCount(0)
{
    DTRACE();

    m_Reflection=NULL;

	m_Size.x=0; m_Size.y=0;
	m_SizeMove.x=0; m_SizeMove.y=0;
	m_Unit=NULL;
	m_Point=NULL;
    m_Move=NULL;

	m_GroupSize.x=0; m_GroupSize.y=0;
	m_Group=NULL;
    m_GroupVis=NULL;

    m_AD_Obj_cnt = 0;

    m_GroundZ = WATER_LEVEL;
    m_GroundZBase = WATER_LEVEL - 64;

    m_TraceStopObj = NULL;

	m_LightMain=D3DXVECTOR3(250.0f,-50.0f,-250.0f);
	D3DXVec3Normalize(&m_LightMain,&m_LightMain);

    m_Water = NULL;
    m_VisWater = NULL;
    m_VisibleGroupsCount = 0;

	m_IdsCnt=0;
	m_Ids=NULL;

	m_Side=NULL;
	m_SideCnt=0;

    m_EffectsCnt = 0;

	m_MacrotextureSize=1;
	m_Macrotexture=NULL;

    // zakker

    m_minz = 10000.0;
    m_maxz = -10000.0;
    D3DXMatrixIdentity(&m_Identity);

    m_EffectSpawners = NULL;
    m_EffectSpawnersCnt = 0;

    

    m_ShadowVB = NULL;

    m_ShadeTime = 0;
    m_ShadeOn = false;

    m_NeutralSideColorTexture = NULL;

    //m_Reflection->Tex()->SetPriority(0xFFFFFFFF);

    CSound::Init();

    m_NextLogicObject = NULL;

    memset(m_SkyTex, 0, sizeof(m_SkyTex));

    m_CameraAngle = 0;
    m_WaterNormalLen = 1;

    m_TargetMusicVolume = 1.0f;
    m_StoreCurrentMusicVolume = 1.0f;
    m_DeviceState = NULL;

    // init dificulty
    m_Difficulty.k_damage_enemy_to_player = 1.0f;
    m_Difficulty.k_time_before_maintenance = 1.0f;
	m_Difficulty.k_friendly_fire = 1.0f;

    CBlockPar *repl = g_MatrixData->BlockGetNE(PAR_REPLACE);
    if (repl)
    {
        CWStr t1(repl->ParGetNE(PAR_REPLACE_DIFFICULTY), g_MatrixHeap);

        if (!t1.IsEmpty())
        {

            CBlockPar *dif = g_MatrixData->BlockGetNE(PAR_SOURCE_DIFFICULTY);
            if (dif)
            {
                CWStr t2(g_MatrixHeap);
                t2 = dif->ParGetNE(t1);
                if (!t2.IsEmpty())
                {
                    // The second digit selects a stock handicap variant within the same level.
                    const auto *code = t1.Get();
                    if (t1.GetLen() == 2 && code[0] >= L'1' && code[0] <= L'4' &&
                        code[1] >= L'0' && code[1] <= L'9')
                        m_Difficulty.aiLevel = code[0] - L'0';
                    if (!g_Config.m_ImprovedAI)
                        m_Difficulty.k_damage_enemy_to_player = 1.0f + float(t2.GetDoublePar(0,L",") / 100.0);
                    m_Difficulty.k_time_before_maintenance = 1.0f + float(t2.GetDoublePar(1,L",") / 100.0);
					m_Difficulty.k_friendly_fire = 1.0f + float(t2.GetDoublePar(2,L",") / 100.0);
                    if (m_Difficulty.k_damage_enemy_to_player < 0.01f) m_Difficulty.k_damage_enemy_to_player = 0.01f;
                    if (m_Difficulty.k_time_before_maintenance < 0.01f) m_Difficulty.k_time_before_maintenance = 0.01f;
					if (m_Difficulty.k_friendly_fire < 0.01f) m_Difficulty.k_friendly_fire = 0.01f;
                }
            }
        }
    }
}

CMatrixMap::~CMatrixMap()
{
    DTRACE();

	//Clear(); do not call Clear method from this destructor!!!!!! it will be called from CMatrixMapLogic Clear

}


void CMatrixMap::Clear(void)
{
    ClearBattleScript();
    DTRACE();

    m_RN.Clear();
    m_BridgeUnderpasses.Clear();
    ClearWarFogMemory();

    m_Minimap.Clear();
	StaticClear();

    // clear effects

    while(m_EffectsFirst)
    {
#ifdef _DEBUG
        SubEffect(DEBUG_CALL_INFO,m_EffectsFirst);
#else
        SubEffect(m_EffectsFirst);
#endif
    }

    if (m_EffectSpawners)
    {
        for (int i = 0; i<m_EffectSpawnersCnt; ++i)
        {
            m_EffectSpawners[i].~CEffectSpawner();
        }
        HFree(m_EffectSpawners, g_MatrixHeap);
    }
    m_EffectSpawnersCnt = 0;
    m_EffectSpawners = NULL;
    CMatrixEffect::ClearEffects();


	MacrotextureClear();
	WaterClear();
	GroupClear();

    UnitClear();
	IdsClear();
	ClearSide();

    CTerSurface::ClearSurfaces();
    CBottomTextureUnion::Clear();
    CSkinManager::Clear();
    CSound::Clear();

    if (IS_VB(m_ShadowVB)) DESTROY_VB(m_ShadowVB);

    m_Cursor.Clear();
    m_DI.Clear();

    if (m_DeviceState != NULL)
    {
        HDelete(CDeviceState, m_DeviceState, g_MatrixHeap);
        m_DeviceState = NULL;
    }
}

void CMatrixMap::IdsClear()
{
    DTRACE();

	if(m_Ids)
    {
		for(int i=0;i<m_IdsCnt;i++)
        {
            m_Ids[i].~CWStr();
		}
		HFree(m_Ids,g_MatrixHeap); m_Ids=NULL; 
	}
	m_IdsCnt=0;
}


void CMatrixMap::RobotPreload(void)
{
    g_LoadProgress->SetCurLP(LP_PRELOADROBOTS);
    g_LoadProgress->InitCurLP(ROBOT_HEAD_CNT+ROBOT_CHASSIS_CNT+ROBOT_WEAPON_CNT+ROBOT_ARMOR_CNT
        - int(!m_RegeneratorEnabled) - int(!m_ArsenalHullEnabled));
    int curlp = 0;


    ZeroMemory(m_RobotWeaponMatrix,sizeof(m_RobotWeaponMatrix));

    CWStr tstr(g_MatrixHeap),tstr2(g_MatrixHeap);

    for(int i=1;i<=ROBOT_HEAD_CNT;i++)
    {
        if (i==RUK_HEAD_REGENERATOR && !m_RegeneratorEnabled) continue;
        CVectorObject * vo = (CVectorObject *)g_Cache->Get(cc_VO, BattleRobotModel(L"Head", i, CWStr(OBJECT_PATH_ROBOT_HEAD).Add(i).Add(L".vo")).Get());

        vo->PrepareSpecial(OLF_MULTIMATERIAL_ONLY, CSkinManager::GetSkin, GSP_SIDE);

        g_LoadProgress->SetCurLPPos(curlp++);
    }
    for(int i=1;i<=ROBOT_CHASSIS_CNT;i++)
    {
        CVectorObject * vo = (CVectorObject *)g_Cache->Get(cc_VO, BattleRobotModel(L"Chassis", i, CWStr(OBJECT_PATH_ROBOT_CHASSIS).Add(i).Add(L".vo")).Get());
        vo->PrepareSpecial(OLF_MULTIMATERIAL_ONLY, CSkinManager::GetSkin, GSP_SIDE);

        if (i == RUK_CHASSIS_PNEUMATIC)
        {
            CMatrixRobot::BuildPneumaticData(vo);
        }

        g_LoadProgress->SetCurLPPos(curlp++);
    }
    for(int i=1;i<=ROBOT_WEAPON_CNT;i++)
    {
        CVectorObject * vo = (CVectorObject *)g_Cache->Get(cc_VO, BattleRobotModel(L"Weapon", i, CWStr(OBJECT_PATH_ROBOT_WEAPON).Add(i).Add(L".vo")).Get());
        vo->PrepareSpecial(OLF_MULTIMATERIAL_ONLY, CSkinManager::GetSkin, GSP_SIDE);

        g_LoadProgress->SetCurLPPos(curlp++);
    }

    for(int i=0;i<ROBOT_ARMOR_CNT;i++)
    {
        if (i+1==RUK_ARMOR_ARSENAL && !m_ArsenalHullEnabled) continue;
        CVectorObject * vo = (CVectorObject *)g_Cache->Get(cc_VO, BattleRobotModel(L"Armor", i+1, CWStr(OBJECT_PATH_ROBOT_ARMOR).Add(i+1).Add(L".vo")).Get());
        vo->PrepareSpecial(OLF_MULTIMATERIAL_ONLY, CSkinManager::GetSkin, GSP_SIDE);
        if (!vo->GetMatrixById(0,1))
            ERROR_S(L"Robot hull is missing attachment matrix 1, type " + CWStr(i+1));
        g_LoadProgress->SetCurLPPos(curlp++);

        int n = vo->GetMatrixCount();

        for(int u=0;u<n;u++)
        {
            if(vo->GetMatrixId(u) < 20) continue;
            tstr.Set(vo->GetMatrixName(u));

            int cntp=tstr.GetCountPar(L",");
            for(int p=0;p<cntp;p++)
            {
                tstr2=tstr.GetStrPar(p,L",").Trim();
                if(p==0 && tstr2!=L"W") break;
                else if(p==0)
                {
                    if(m_RobotWeaponMatrix[i].cnt>=ROBOT_WEAPONS_PER_ROBOT_CNT) break;
                    m_RobotWeaponMatrix[i].list[m_RobotWeaponMatrix[i].cnt].id = vo->GetMatrixId(u);
                    ++m_RobotWeaponMatrix[i].cnt;
                    continue;
                }

                if(tstr2.IsOnlyInt())
                {
                    if (tstr2.GetInt()<1 || tstr2.GetInt()>ROBOT_WEAPON_CNT)
                        ERROR_S(L"Robot hull weapon attachment has an invalid weapon type: " + tstr);
                    if((m_RobotWeaponMatrix[i].list[m_RobotWeaponMatrix[i].cnt-1].access_invert & (~SETBIT(31))) == 0)
                    {
                        if(tstr2.GetInt() == RUK_WEAPON_BOMB || tstr2.GetInt() == RUK_WEAPON_MORTAR)
                            m_RobotWeaponMatrix[i].extra++;
                        else
                            m_RobotWeaponMatrix[i].common++;
                    }
                    m_RobotWeaponMatrix[i].list[m_RobotWeaponMatrix[i].cnt-1].access_invert |= (DWORD(1)<<(tstr2.GetInt()-1));
                } else if(tstr2==L"I")
                {
                    m_RobotWeaponMatrix[i].list[m_RobotWeaponMatrix[i].cnt-1].access_invert |= SETBIT(31);
                }
            }
        }

        // sort by id
        for(int u=0;u<m_RobotWeaponMatrix[i].cnt-1;u++)
        {
            for(int t=u+1;t<m_RobotWeaponMatrix[i].cnt;t++)
            {
                if(m_RobotWeaponMatrix[i].list[u].id>m_RobotWeaponMatrix[i].list[t].id)
                {
                    SRobotWeaponMatrix::SW temp=m_RobotWeaponMatrix[i].list[u];
                    m_RobotWeaponMatrix[i].list[u]=m_RobotWeaponMatrix[i].list[t];
                    m_RobotWeaponMatrix[i].list[t]=temp;
                }
            }
        }

    }
}


void CMatrixMap::UnitClear(void)
{
    DTRACE();

	if(m_Unit!=NULL) { HFree(m_Unit,g_MatrixHeap); m_Unit=NULL; }
	if(m_Point!=NULL) { HFree(m_Point,g_MatrixHeap); m_Point=NULL; }
    if(m_Move!=NULL) { HFree(m_Move,g_MatrixHeap); m_Move=NULL; }
}

void CMatrixMap::UnitInit(int sx,int sy)
{
    DTRACE();

	UnitClear();

	m_Size.x=sx;
	m_Size.y=sy;
	m_SizeMove.x=sx*MOVE_CNT;
	m_SizeMove.y=sy*MOVE_CNT;
	int cnt=sx*sy;

	m_Unit=(SMatrixMapUnit *)HAllocClear(sizeof(SMatrixMapUnit)*cnt,g_MatrixHeap);
	
    m_Point=(SMatrixMapPoint *)HAllocClear(sizeof(SMatrixMapPoint)*(sx+1)*(sy+1),g_MatrixHeap);
	
    m_Move=(SMatrixMapMove *)HAllocClear(sizeof(SMatrixMapMove)*m_SizeMove.x*m_SizeMove.y,g_MatrixHeap);

    /*
	SMatrixMapUnit * un=m_Unit;
	while(cnt>0) {
		un->m_TextureTop=-1;
		un++;
		cnt--;
	}
    */
}


DWORD CMatrixMap::GetColor(float wx,float wy)
{
    DTRACE();

    //static int ccc = 0;
    //CDText::T("COLOR", CStr(ccc++));

    float scaledx = wx*INVERT(GLOBAL_SCALE);
    float scaledy = wy*INVERT(GLOBAL_SCALE);

	int x = TruncFloat(scaledx);
    int y = TruncFloat(scaledy);

	SMatrixMapUnit * un=UnitGetTest(x,y);
	if((un==NULL) || (un->IsWater())) return m_AmbientColorObj;

    float kx = scaledx - float(x);
    float ky = scaledy - float(y);
	
    SMatrixMapPoint *mp = PointGet(x,y);
    int temp0r, temp0g, temp0b;
    int temp1r, temp1g, temp1b;
    int temp2r, temp2g, temp2b;
    int temp3r, temp3g, temp3b;

    // color 0;
    temp0r = ((mp->color >> 16) & 255) + mp->lum_r; 
    temp0g = ((mp->color >> 8) & 255) + mp->lum_g; 
    temp0b = ((mp->color >> 0) & 255) + mp->lum_b; 

    // color 1;
    SMatrixMapPoint *mp0 = mp + 1;
    temp1r = ((mp0->color >> 16) & 255) + mp0->lum_r; 
    temp1g = ((mp0->color >> 8) & 255) + mp0->lum_g; 
    temp1b = ((mp0->color >> 0) & 255) + mp0->lum_b; 

    // color 2;
    mp0 = (mp+m_Size.x+1);
    temp2r = ((mp0->color >> 16) & 255) + mp0->lum_r;
    temp2g = ((mp0->color >> 8) & 255) + mp0->lum_g;
    temp2b = ((mp0->color >> 0) & 255) + mp0->lum_b;

    // color 2;
    mp0 = (mp+m_Size.x+2);
    temp3r = ((mp0->color >> 16) & 255) + mp0->lum_r;
    temp3g = ((mp0->color >> 8) & 255) + mp0->lum_g;
    temp3b = ((mp0->color >> 0) & 255) + mp0->lum_b;

    int r = Float2Int(LERPFLOAT(ky, LERPFLOAT(kx, temp0r, temp1r), LERPFLOAT(kx, temp2r, temp3r)));
    int g = Float2Int(LERPFLOAT(ky, LERPFLOAT(kx, temp0g, temp1g), LERPFLOAT(kx, temp2g, temp3g)));
    int b = Float2Int(LERPFLOAT(ky, LERPFLOAT(kx, temp0b, temp1b), LERPFLOAT(kx, temp2b, temp3b)));
    if (r > 255) r = 255;
    if (g > 255) g = 255;
    if (b > 255) b = 255;

    return (r << 16) | (g << 8) | (b);
}
float CMatrixMap::GetZInterpolatedLand(float wx,float wy)
{
    DTRACE();

	int x = Float2Int((float)floor(wx * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE)));
	int y = Float2Int((float)floor(wy * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE)));

    D3DXVECTOR3 xx[4],yy[4], ox, oy;
    float fx(x * (GLOBAL_SCALE*MAP_GROUP_SIZE)),fy(y * (GLOBAL_SCALE*MAP_GROUP_SIZE)),z;
    
    float tx = (wx - fx) * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE);
    float ty = (wy - fy) * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE);
    if (tx < 0) tx = 1.0f + tx;
    if (ty < 0) ty = 1.0f + ty;

    for (int j=0; j<=3; ++j)
    {
        int cy = y + j - 1;
        float prex_z = GetGroupMaxZLand(x-2,cy);
        if (prex_z < m_GroundZBaseMiddle) prex_z = m_GroundZBaseMiddle;
        else if (prex_z > m_GroundZBaseMax) prex_z = m_GroundZBaseMax;
        for (int i=0; i<=3; ++i)
        {
            int cx = x + i - 1;

            // along x
            xx[i].x = cx * (GLOBAL_SCALE*MAP_GROUP_SIZE);
            xx[i].y = cy * (GLOBAL_SCALE*MAP_GROUP_SIZE);
            z = GetGroupMaxZLand(cx,cy);
            if (z < m_GroundZBaseMiddle) z = m_GroundZBaseMiddle;
            else if (z > m_GroundZBaseMax) z = m_GroundZBaseMax;
            xx[i].z = max(prex_z, z); //(prex_z + z) * 0.5f;
            prex_z = z;
        }
        SBSplineKoefs   kx;
        CalcBSplineKoefs2(kx, xx[0], xx[1], xx[2], xx[3]);
        CalcBSplinePoint(kx, yy[j], tx);
    }

    SBSplineKoefs   ky;
    CalcBSplineKoefs2(ky, yy[0], yy[1], yy[2], yy[3]);
    CalcBSplinePoint(ky, oy, ty);
    return oy.z;
}

float CMatrixMap::GetZInterpolatedObj(float wx,float wy)
{
    DTRACE();

	int x = Float2Int((float)floor(wx * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE)));
	int y = Float2Int((float)floor(wy * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE)));

    D3DXVECTOR3 xx[4],yy[4], ox, oy;
    float fx(x * (GLOBAL_SCALE*MAP_GROUP_SIZE)),fy(y * (GLOBAL_SCALE*MAP_GROUP_SIZE)),z;
    
    float tx = (wx - fx) * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE);
    float ty = (wy - fy) * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE);
    if (tx < 0) tx = 1.0f + tx;
    if (ty < 0) ty = 1.0f + ty;

    for (int j=0; j<=3; ++j)
    {
        int cy = y + j - 1;
        float prex_z = GetGroupMaxZObj(x-2,cy);
        for (int i=0; i<=3; ++i)
        {
            int cx = x + i - 1;

            // along x
            xx[i].x = cx * (GLOBAL_SCALE*MAP_GROUP_SIZE);
            xx[i].y = cy * (GLOBAL_SCALE*MAP_GROUP_SIZE);
            z = GetGroupMaxZObj(cx,cy);
            xx[i].z = max(prex_z, z); //(prex_z + z) * 0.5f;
            prex_z = z;
        }
        SBSplineKoefs   kx;
        CalcBSplineKoefs2(kx, xx[0], xx[1], xx[2], xx[3]);
        CalcBSplinePoint(kx, yy[j], tx);
    }

    SBSplineKoefs   ky;
    CalcBSplineKoefs2(ky, yy[0], yy[1], yy[2], yy[3]);
    CalcBSplinePoint(ky, oy, ty);
    return oy.z;
}

float CMatrixMap::GetZInterpolatedObjRobots(float wx,float wy)
{
    DTRACE();

	int x = Float2Int((float)floor(wx*INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE)));
	int y = Float2Int((float)floor(wy*INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE)));

    D3DXVECTOR3 xx[4],yy[4], ox, oy;
    float fx(x * (GLOBAL_SCALE*MAP_GROUP_SIZE)),fy(y * (GLOBAL_SCALE*MAP_GROUP_SIZE)),z;
    
    float tx = (wx - fx) * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE);
    float ty = (wy - fy) * INVERT(GLOBAL_SCALE*MAP_GROUP_SIZE);
    if (tx < 0) tx = 1.0f + tx;
    if (ty < 0) ty = 1.0f + ty;

    for (int j=0; j<=3; ++j)
    {
        int cy = y + j - 1;
        float prex_z = GetGroupMaxZObjRobots(x-2,cy);
        for (int i=0; i<=3; ++i)
        {
            int cx = x + i - 1;

            // along x
            xx[i].x = cx * (GLOBAL_SCALE*MAP_GROUP_SIZE);
            xx[i].y = cy * (GLOBAL_SCALE*MAP_GROUP_SIZE);
            z = GetGroupMaxZObjRobots(cx,cy);
            xx[i].z = max(prex_z, z); //(prex_z + z) * 0.5f;
            prex_z = z;
        }
        SBSplineKoefs   kx;
        CalcBSplineKoefs2(kx, xx[0], xx[1], xx[2], xx[3]);
        CalcBSplinePoint(kx, yy[j], tx);
    }

    SBSplineKoefs   ky;
    CalcBSplineKoefs2(ky, yy[0], yy[1], yy[2], yy[3]);
    CalcBSplinePoint(ky, oy, ty);
    return oy.z;

}

float CMatrixMap::GetZLand(double wx,double wy)
{
    DTRACE();

	int x=TruncDouble(wx*INVERT(GLOBAL_SCALE));
	int y=TruncDouble(wy*INVERT(GLOBAL_SCALE));

	SMatrixMapUnit * un=UnitGetTest(x,y);
	if (un==NULL || !un->IsLand()) return 0;

	wx -= x * GLOBAL_SCALE;
	wy -= y * GLOBAL_SCALE;


    SMatrixMapPoint *mp = PointGet(x,y);

    D3DXVECTOR3 p0,p2;
	p0.x=0;
	p0.y=0;
	p0.z=mp->z;
	p2.x=GLOBAL_SCALE;
	p2.y=GLOBAL_SCALE;
	p2.z=(mp+m_Size.x+2)->z;

	if(wy<wx)
    {
        D3DXVECTOR3 p1;
        D3DXPLANE pl;

        p1.x=GLOBAL_SCALE;
	    p1.y=0;
	    p1.z=(mp+1)->z;

	    D3DXPlaneFromPoints(&pl,&p0,&p1,&p2);
        float cc = -1.0f / pl.c;
        float a1 = pl.a * cc;
        float b1 = pl.b * cc;
        float c1 = pl.d * cc;
    	        
        return float(a1 * wx + b1 * wy + c1);
    } else
    {
        D3DXVECTOR3 p3;
        D3DXPLANE pl;
        p3.x=0;
	    p3.y=GLOBAL_SCALE;
	    p3.z=(mp+m_Size.x+1)->z;

        D3DXPlaneFromPoints(&pl,&p0,&p2,&p3);
        float cc = -1.0f / pl.c;
        float a2 = pl.a * cc;
        float b2 = pl.b * cc;
        float c2 = pl.d * cc;

	    return float(a2 * wx + b2 * wy + c2);
    }
}

float CMatrixMap::GetZ(float wx,float wy)
{
    DTRACE();

	int x=TruncFloat(wx*INVERT(GLOBAL_SCALE));
	int y=TruncFloat(wy*INVERT(GLOBAL_SCALE));

	SMatrixMapUnit * un=UnitGetTest(x,y);
	if (un==NULL) return -1000.0f;
    if (!un->IsBridge()) {if (un->IsWater()) return -1000.0f;}
    if (un->IsFlat()) return un->a1;

	wx -= x * GLOBAL_SCALE;
	wy -= y * GLOBAL_SCALE;

	if(wy<wx)
    {
        return un->a1 * wx + un->b1 * wy + un->c1;
    } else
    {
	    return un->a2 * wx + un->b2 * wy + un->c2;
    }
}

float CMatrixMap::GetRobotSurfaceZ(float wx, float wy, bool lower)
{
    if (lower && m_BridgeUnderpasses.HasCell(TruncFloat(wx / GLOBAL_SCALE_MOVE),
                                             TruncFloat(wy / GLOBAL_SCALE_MOVE)))
        return m_BridgeUnderpasses.Ground(wx,wy);
    return GetZ(wx,wy);
}

bool CMatrixMap::CanOccupyMoveCell(int chassis,int size,int x,int y,bool lower)
{
    if (chassis<0 || chassis>=5 || size<1 || size>5 || x<0 || y<0 ||
        x>m_SizeMove.x-size || y>m_SizeMove.y-size) return false;
    if (lower) return size==ROBOT_MOVECELLS_PER_SIZE &&
        m_BridgeUnderpasses.CanOccupy(*this,x,y,chassis);
    return !(MoveGet(x,y)->m_Stop & (1u << (chassis+6*(size-1))));
}

void CMatrixMap::GetNormal(D3DXVECTOR3 *out, float wx,float wy, bool check_water)
{
    DTRACE();

    float scaledx = wx/GLOBAL_SCALE;
    float scaledy = wy/GLOBAL_SCALE;

	int x=TruncFloat(scaledx);
	int y=TruncFloat(scaledy);

	SMatrixMapUnit * un=UnitGetTest(x,y);


    if((un==NULL) || un->IsFlat())
    {
water:
        out->x = 0;
        out->y = 0;
        out->z = 1;
        return;
    }

    if (un->IsBridge())
    {
        D3DXVECTOR3 norm(GetZ(wx-(GLOBAL_SCALE*0.5f),wy) - GetZ(wx+(GLOBAL_SCALE*0.5f),wy),
                         GetZ(wx,wy-(GLOBAL_SCALE*0.5f)) - GetZ(wx,wy+(GLOBAL_SCALE*0.5f)),GLOBAL_SCALE);
        D3DXVec3Normalize(out, &norm);
        return;

    } else 
    if (un->IsWater())
    {
        goto water;
    }


    float kx = scaledx - float(x);
    float ky = scaledy - float(y);

    SMatrixMapPoint *mp0 = PointGet(x,y);
    SMatrixMapPoint *mp1 = mp0 + 1;
    SMatrixMapPoint *mp2 = (mp0+m_Size.x+1);
    SMatrixMapPoint *mp3 = (mp0+m_Size.x+2);

    if (check_water && ((mp0->z < 0) || (mp1->z < 0) || (mp2->z < 0) || (mp3->z < 0) )) goto water;

    D3DXVECTOR3 v1 = LERPVECTOR(kx, mp0->n, mp1->n);
    D3DXVECTOR3 v2 = LERPVECTOR(kx, mp2->n, mp3->n);

    D3DXVec3Normalize(out, &(LERPVECTOR(ky,v1,v2)));
}


bool CMatrixMap::UnitPick(const D3DXVECTOR3 & orig, const D3DXVECTOR3 & dir, const CRect & ar, int * ox, int * oy, float * ot)
{
    DTRACE();

	int x,y;
	D3DXVECTOR3 p0,p1,p2,p3;
	SMatrixMapUnit * un;
	float t,m_Unit,v;

	float mt=1e30f;
	bool rv=false;

	for(y=max(0,ar.top);y<min(m_Size.y,ar.bottom);y++) {
		for(x=max(0,ar.left);x<min(m_Size.x,ar.right);x++) {
			un=UnitGet(x,y);
			if(!un->IsLand()) continue;

			p0.x=GLOBAL_SCALE*(x);
			p0.y=GLOBAL_SCALE*(y);
			p0.z=PointGet(x,y)->z;
			p1.x=GLOBAL_SCALE*(x+1);
			p1.y=GLOBAL_SCALE*(y);
			p1.z=PointGet(x+1,y)->z;
			p2.x=GLOBAL_SCALE*(x+1);
			p2.y=GLOBAL_SCALE*(y+1);
			p2.z=PointGet(x+1,y+1)->z;
			p3.x=GLOBAL_SCALE*(x);
			p3.y=GLOBAL_SCALE*(y+1);
			p3.z=PointGet(x,y+1)->z;

			if(IntersectTriangle(orig,dir,p0,p1,p2,t,m_Unit,v) || IntersectTriangle(orig,dir,p0,p2,p3,t,m_Unit,v))  {
				if(t<mt) {
					mt=t;
					if(ox!=NULL) *ox=x;
					if(oy!=NULL) *oy=y;
					if(ot!=NULL) *ot=mt;
					rv=true;
				}
			}
		}
	}
	return rv;
}

bool CMatrixMap::PointPick(const D3DXVECTOR3 & orig, const D3DXVECTOR3 & dir, const CRect & ar, int * ox, int * oy)
{
    DTRACE();

	int x,y;
	if(!UnitPick(orig,dir,ar,&x,&y)) return false;

	D3DXVECTOR3 p;

	p.x=GLOBAL_SCALE*(x);
	p.y=GLOBAL_SCALE*(y);
	p.z=PointGet(x,y)->z;
	float d0=DistLinePoint(orig,orig+dir,p);
	
	p.x=GLOBAL_SCALE*(x+1);
	p.y=GLOBAL_SCALE*(y);
	p.z=PointGet(x+1,y)->z;
	float d1=DistLinePoint(orig,orig+dir,p);

	p.x=GLOBAL_SCALE*(x+1);
	p.y=GLOBAL_SCALE*(y+1);
	p.z=PointGet(x+1,y+1)->z;
	float d2=DistLinePoint(orig,orig+dir,p);

	p.x=GLOBAL_SCALE*(x);
	p.y=GLOBAL_SCALE*(y+1);
	p.z=PointGet(x,y+1)->z;
	float d3=DistLinePoint(orig,orig+dir,p);

	if(d1<=d0 && d1<=d2 && d1<=d3) x++;
	else if(d2<=d0 && d2<=d1 && d2<=d3) { x++; y++; }
	else if(d3<=d0 && d3<=d1 && d3<=d2) y++;

	if(ox!=NULL) *ox=x;
	if(oy!=NULL) *oy=y;

	return true;
}

bool CMatrixMap::UnitPickGrid(const D3DXVECTOR3 & orig, const D3DXVECTOR3 & dir, int * ox, int * oy)
{
    DTRACE();

	D3DXPLANE pl;
	D3DXPlaneFromPoints(&pl,&D3DXVECTOR3(0,0,0),&D3DXVECTOR3(1.0f,0,0),&D3DXVECTOR3(0,1.0f,0));
//	D3DXPlaneNormalize(&pl,&pl);

	D3DXVECTOR3 v;
	if(D3DXPlaneIntersectLine(&v,&pl,&orig,&(orig+dir*1000000.0f))==NULL) return false;

	if(ox!=NULL) *ox=TruncFloat(v.x/GLOBAL_SCALE);
	if(oy!=NULL) *oy=TruncFloat(v.y/GLOBAL_SCALE);

	return true;
}

bool CMatrixMap::UnitPickWorld(const D3DXVECTOR3 & orig, const D3DXVECTOR3 & dir, float * ox, float * oy)
{
	D3DXPLANE pl;
	D3DXPlaneFromPoints(&pl,&D3DXVECTOR3(0,0,0),&D3DXVECTOR3(1.0f,0,0),&D3DXVECTOR3(0,1.0f,0));
//	D3DXPlaneNormalize(&pl,&pl);

	D3DXVECTOR3 v;
	if(D3DXPlaneIntersectLine(&v,&pl,&orig,&(orig+dir*1000000.0f))==NULL) return false;

	if(ox!=NULL) *ox=v.x;
	if(oy!=NULL) *oy=v.y;

	return true;
}

void CMatrixMap::StaticClear(void)
{
    DTRACE();

    for(;m_AllObjects.Len() > 0;)
    {
        StaticDelete(*m_AllObjects.Buff<CMatrixMapStatic *>());
    }

    CMatrixMapObject::ClearTextures();
    
}

#ifdef _DEBUG
#include "stdio.h"
#endif

void CMatrixMap::StaticDelete(CMatrixMapStatic * ms)
{
    DTRACE();

    if (ms->IsDIP()) return; // already deleted
    ms->SetDIP();

    if (m_NextLogicObject == ms) 
    {
        m_NextLogicObject = ms->GetNextLogic();
    }

    CMatrixMapStatic::RemoveFromSorted(ms);

    CMatrixMapStatic ** sb = m_AllObjects.Buff<CMatrixMapStatic *>();
    CMatrixMapStatic ** se = m_AllObjects.BuffEnd<CMatrixMapStatic *>();
    CMatrixMapStatic ** ses = se - 1;

	if(ms->InLT())
    {
        ms->DelLT();
        // remove this object from end of array
        while (sb < se)
        {
            --se;
            if (*se == ms && ses != se)
            {
                *se = *ses;
            }
        }
    } else
    {
        // remove this object from begin of array
        while (sb < se)
        {
            if (*sb == ms && ses != sb)
            {
                *sb = *ses;
            }
            ++sb;
        }
    }
    m_AllObjects.SetLenNoShrink(m_AllObjects.Len() - sizeof(CMatrixMapStatic *));

//#ifdef _DEBUG
//    CWStr c(L"Del obj ");
//    if (ms->GetObjectType()==OBJECT_TYPE_MAPOBJECT) c+=L" mapobj: ";
//	else if(ms->GetObjectType()==OBJECT_TYPE_ROBOTAI) c+=L" robot: ";
//	else if(ms->GetObjectType()==OBJECT_TYPE_BUILDING) c+=L" build: ";
//    else if(ms->GetObjectType()==OBJECT_TYPE_CANNON) c+=L" cannon: ";
//    else if(ms->GetObjectType()==OBJECT_TYPE_FLYER) c+=L" flyer: ";
//    c.AddHex(ms);
//    c += L"\n";
//    SLOG("objlog.txt", c.Get());
//#endif

	if(ms->GetObjectType() == OBJECT_TYPE_MAPOBJECT)
    {
		HDelete(CMatrixMapObject,(CMatrixMapObject *)ms,g_MatrixHeap);
	} else
    if(ms->IsRobot())
    {
		HDelete(CMatrixRobotAI,(CMatrixRobotAI *)ms,g_MatrixHeap);
	} else
    if(ms->IsCannon())
    {
		HDelete(CMatrixCannon,(CMatrixCannon *)ms,g_MatrixHeap);
	} else
    if(ms->IsFlyer())
    {
		HDelete(CMatrixFlyer,(CMatrixFlyer *)ms,g_MatrixHeap);
	} else
    if(ms->IsBuilding())
    {
		HDelete(CMatrixBuilding,(CMatrixBuilding *)ms,g_MatrixHeap);
	} else ERROR_E;


}

//CMatrixMapStatic * CMatrixMap::StaticAdd(EObjectType type, bool add_to_logic)
//{
//    DTRACE();
//
//	CMatrixMapStatic * ms;
//	if (type==OBJECT_TYPE_MAPOBJECT) ms=HNew(g_MatrixHeap) CMatrixMapObject();
//	else if(type==OBJECT_TYPE_ROBOTAI) ms=HNew(g_MatrixHeap) CMatrixRobotAI();
//	else if(type==OBJECT_TYPE_BUILDING) ms=HNew(g_MatrixHeap) CMatrixBuilding();
//    else if(type==OBJECT_TYPE_CANNON) ms=HNew(g_MatrixHeap) CMatrixCannon();
//    else if(type==OBJECT_TYPE_FLYER) ms=HNew(g_MatrixHeap) CMatrixFlyer();
//	else ERROR_E;
//
////#ifdef _DEBUG
////    CWStr c(L"New obj ");
////    if (type==OBJECT_TYPE_MAPOBJECT) c+=L" mapobj: ";
////	else if(type==OBJECT_TYPE_ROBOTAI) c+=L" robot: ";
////	else if(type==OBJECT_TYPE_BUILDING) c+=L" build: ";
////    else if(type==OBJECT_TYPE_CANNON) c+=L" cannon: ";
////    else if(type==OBJECT_TYPE_FLYER) c+=L" flyer: ";
////    c.AddHex(ms);
////    c += L"\n";
////    SLOG("objlog.txt", c.Get());
////#endif
//    
//    m_AllObjects.Expand(sizeof(CMatrixMapStatic *));
//    CMatrixMapStatic ** e = m_AllObjects.BuffEnd<CMatrixMapStatic *>();
//    *(e-1) = ms;
//
//
//	if(add_to_logic && type!=OBJECT_TYPE_MAPOBJECT)
//    {
//		ms->AddLT();
//	}
//
//	return ms;
//}



void CMatrixMap::MacrotextureClear()
{
    DTRACE();

	if(m_Macrotexture) {
		m_Macrotexture=NULL;
	}
}

void CMatrixMap::MacrotextureInit(const CWStr& path)
{
    DTRACE();

	MacrotextureClear();

	m_Macrotexture=(CTextureManaged *)g_Cache->Get(cc_TextureManaged,path.Get());

	int cnt=path.GetCountPar(L"?");
	for(int i=1;i<cnt;i++) {
		CWStr op(path.GetStrPar(i,L"?").Trim(), g_CacheHeap);
		if(op.CompareFirst(L"SIM")) m_MacrotextureSize=op.GetInt();
	}

}



void CMatrixMap::ClearSide()
{
    DTRACE();

	if(m_Side)
    {
		for(int i=0;i<m_SideCnt;i++)
        {
			m_Side[i].CMatrixSideUnit::~CMatrixSideUnit();
		}
		HFree(m_Side,g_MatrixHeap);
		m_Side=NULL;
	}
    m_PlayerSide = NULL;
    m_BattleCoalition = false;
    m_AuthoredPlayerColor = false;
    m_ObserverMode = false;
    m_ObserverPreviousAuto = false;
    m_BattlePlayerSide = DEFAULT_BATTLE_PLAYER_SIDE;
    m_LegacyPlayerSideName = L"";
    memset(m_BattleAlliance, 0, sizeof(m_BattleAlliance));
    if (m_NeutralSideColorTexture)
    {
        CCache::Destroy(m_NeutralSideColorTexture);
        m_NeutralSideColorTexture = NULL;
    }
	m_SideCnt=0;
}

//void CMatrixMap::LoadTactics(CBlockPar & bp)
//{
//    DTRACE();
//    //bp.SaveInTextFile(L"#tactics.txt");
//    for(int sides = 1; sides <= 3; sides++){
//        CMatrixSideUnit* side = GetSideById(sides);
//        side->m_TacticsPar = bp.BlockPathGet(L"Tactics");
//    }
//}

namespace {
    constexpr int legacySides = 4;
    constexpr int pirateSide = 5;
    const struct {
        const wchar_t *name;
        const wchar_t *previousKey;
        DWORD color;
        DWORD minimap;
    } extraSides[] = {
        {L"Pirates", L"Violet", 0xFFFFFF, 0xFFFFFF},
        {L"Orange",  nullptr,   0xEB4E0F, 0xFF6400},
        {L"Cyan",    nullptr,   0x14AAA0, 0x00FFE6},
        {L"Pink",    L"White",  0xE65AAA, 0xFF82D2}
    };
    static_assert(sizeof(extraSides)/sizeof(extraSides[0]) == BUILTIN_BATTLE_SIDES - legacySides, "Side palette");

    DWORD ReadSideColor(const CWStr &value, int index)
    {
        return (DWORD(value.GetIntPar(index,L",") & 255) << 16) |
               (DWORD(value.GetIntPar(index+1,L",") & 255) << 8) |
                DWORD(value.GetIntPar(index+2,L",") & 255);
    }
}

bool CMatrixMap::SetBattleAlliance(int first, int second, bool allied)
{
    if (first < 1 || first > MAX_BATTLE_SIDES || second < 1 || second > MAX_BATTLE_SIDES || first == second)
        return false;
    CMatrixSideUnit *a = nullptr, *b = nullptr;
    for (int i = 0; i < m_SideCnt; ++i) {
        if (m_Side[i].m_Id == first) a = m_Side + i;
        if (m_Side[i].m_Id == second) b = m_Side + i;
    }
    if (!a || !b) return false;
    if (m_BattleAlliance[first][second] == allied) return true;
    m_BattleAlliance[first][second] = m_BattleAlliance[second][first] = allied;
    a->InvalidateBattleRelations();
    b->InvalidateBattleRelations();
    if (!allied) return true;

    for (auto *obj = CMatrixMapStatic::GetFirstLogic(); obj; obj = obj->GetNextLogic()) {
        if (!obj->IsLiveRobot()) continue;
        const int owner = obj->GetSide();
        if (owner != first && owner != second) continue;
        const int partner = owner == first ? second : first;
        auto *robot = obj->AsRobot();
        auto *building = robot->GetCaptureFactory();
        if (building && building->GetSide() == partner) {
            if (robot->GetBase() == building) robot->AbortBaseCapture();
            else robot->StopCapture();
        }
        auto *env = robot->GetEnv();
        const bool aimed = env->m_Target && env->m_Target->GetSide() == partner && env->TargetType() != 2;
        const bool attacking = env->m_TargetAttack && env->m_TargetAttack->GetSide() == partner;
        if (aimed || attacking) robot->StopFire();
        if (aimed) env->m_Target = nullptr;
        if (attacking) env->m_TargetAttack = nullptr;
        for (auto *contact = env->m_FirstEnemy; contact;) {
            auto *next = contact->m_NextEnemy;
            if (contact->m_Enemy && contact->m_Enemy->GetSide() == partner) env->RemoveFromList(contact);
            contact = next;
        }
    }
    return true;
}

void CMatrixMap::LoadSide(CBlockPar & bp, CStorage & map, const CWStr &mapName)
{
	ClearSide();

    int builtinCount = legacySides;
    bool used[MAX_BATTLE_SIDES + 1] = {};
    auto useSide = [&](int id) {
        if (id < 1 || id > MAX_BATTLE_SIDES) return;
        used[id] = true;
        if (id <= BUILTIN_BATTLE_SIDES) builtinCount = max(builtinCount, id);
    };
    const struct { const wchar_t *table; const wchar_t *column; } owners[] = {
        {DATA_BUILDINGS, DATA_BUILDINGS_SIDE}, {DATA_CANNONS, DATA_CANNONS_SIDE},
        {DATA_ROBOTS, DATA_ROBOTS_SIDE}
    };
    for (const auto &owner : owners) {
        CDataBuf *column = map.GetBuf(owner.table, owner.column, ST_BYTE);
        if (!column || column->GetArraysCount() == 0) continue;
        const byte *sides = column->GetFirst<byte>(0);
        for (DWORD i = 0; i < column->GetArrayLength(0); ++i) useSide(sides[i]);
    }
    CDataBuf *keys = map.GetBuf(DATA_PROPERTIES, DATA_PROPERTIES_NAME, ST_WCHAR);
    CDataBuf *values = map.GetBuf(DATA_PROPERTIES, DATA_PROPERTIES_VALUE, ST_WCHAR);
    CWStr definitions(g_MatrixHeap);
    int mapRows[MAX_BATTLE_SIDES + 1] = {};
    EBattleStrategy strategies[MAX_BATTLE_SIDES + 1]{};
    if (g_Config.m_FactionStrategies) {
        strategies[2] = EBattleStrategy::Aggressive; // Blazer
        strategies[3] = EBattleStrategy::Defensive; // Keller
        strategies[4] = EBattleStrategy::Rush; // Terron
    }
    bool fullIntelligence[MAX_BATTLE_SIDES + 1]{};
    if (keys && values) {
        int entry = keys->FindAsWStr(DATA_BATTLECOALITION);
        if (entry >= 0 && DWORD(entry) < values->GetArraysCount())
            m_BattleCoalition = values->GetAsWStr(entry) == L"1";
        entry = keys->FindAsWStr(DATA_BATTLEPLAYER);
        if (entry >= 0 && DWORD(entry) < values->GetArraysCount()) {
            CWStr player(values->GetAsWStr(entry), g_MatrixHeap);
            wchar_t *end = nullptr;
            const long id = wcstol(player.Get(), &end, 10);
            if (end != player.Get() && !*end && id >= 1 && id <= MAX_BATTLE_SIDES)
                m_BattlePlayerSide = int(id);
        }
        useSide(m_BattlePlayerSide);
        entry = keys->FindAsWStr(L"PBAIStrategies");
        if (entry >= 0 && DWORD(entry) < values->GetArraysCount()) {
            CWStr list(values->GetAsWStr(entry),g_MatrixHeap);
            for (int i=0;i<list.GetCountPar(L"|");++i) {
                const auto row=list.GetStrPar(i,L"|");
                const int id=row.GetIntPar(0,L",");
                if (id<1 || id>MAX_BATTLE_SIDES || row.GetCountPar(L",")!=2) continue;
                const auto mode=row.GetStrPar(1,L",");
                if (mode==L"defensive") strategies[id]=EBattleStrategy::Defensive;
                else if (mode==L"aggressive") strategies[id]=EBattleStrategy::Aggressive;
                else if (mode==L"rush") strategies[id]=EBattleStrategy::Rush;
                else if (mode==L"balanced") strategies[id]=EBattleStrategy::Balanced;
                else continue;
                useSide(id);
            }
        }
        entry=keys->FindAsWStr(L"PBFullIntelligence");
        if (entry>=0 && DWORD(entry)<values->GetArraysCount()) {
            CWStr list(values->GetAsWStr(entry),g_MatrixHeap);
            for (int i=0;i<list.GetCountPar(L",");++i) {
                const auto value=list.GetStrPar(i,L",");
                wchar_t *end=nullptr;
                const long id=wcstol(value.Get(),&end,10);
                if (end==value.Get() || *end || id<1 || id>MAX_BATTLE_SIDES) continue;
                fullIntelligence[id]=true;
                useSide(int(id));
            }
        }
        entry = keys->FindAsWStr(DATA_BATTLEALLIANCEPAIRS);
        if (entry >= 0 && DWORD(entry) < values->GetArraysCount()) {
            CWStr pairs(values->GetAsWStr(entry), g_MatrixHeap);
            for (int i = 0, count = pairs.GetCountPar(L"|"); i < count; ++i) {
                CWStr pair = pairs.GetStrPar(i, L"|");
                if (pair.GetCountPar(L",") != 2) continue;
                int a = pair.GetIntPar(0, L","), b = pair.GetIntPar(1, L",");
                if (a < 1 || b < 1 || a > MAX_BATTLE_SIDES || b > MAX_BATTLE_SIDES || a == b) continue;
                m_BattleAlliance[a][b] = m_BattleAlliance[b][a] = true;
                useSide(a);
                useSide(b);
            }
        } else {
            entry = keys->FindAsWStr(DATA_BATTLEALLIES);
            if (entry >= 0 && DWORD(entry) < values->GetArraysCount()) {
                CWStr allies(values->GetAsWStr(entry), g_MatrixHeap);
                bool members[MAX_BATTLE_SIDES + 1] = {};
                members[PlayerSideId()] = true;
                for (int i = 0, count = allies.GetCountPar(L","); i < count; ++i) {
                    CWStr token = allies.GetStrPar(i, L",");
                    wchar_t *end = nullptr;
                    const long id = wcstol(token.Get(), &end, 10);
                    while (*end == L' ' || *end == L'\t') ++end;
                    if (!*end && id > 0 && id <= MAX_BATTLE_SIDES)
                        members[id] = true;
                }
                for (int a = 1; a <= MAX_BATTLE_SIDES; ++a)
                    if (members[a])
                        for (int b = 1; b <= MAX_BATTLE_SIDES; ++b)
                            m_BattleAlliance[a][b] = members[b];
            }
        }
        entry = keys->FindAsWStr(DATA_SIDERESINFO);
        if (entry >= 0 && DWORD(entry) < values->GetArraysCount()) {
            CWStr resources(values->GetAsWStr(entry), g_MatrixHeap);
            for (int i = 0, count = resources.GetCountPar(L"|"); i < count; ++i) {
                useSide(resources.GetStrPar(i,L"|").GetIntPar(0,L","));
            }
        }
        entry = keys->FindAsWStr(DATA_BATTLESIDES);
        if (entry >= 0 && DWORD(entry) < values->GetArraysCount()) {
            definitions = values->GetAsWStr(entry);
            for (int i = 0, count = definitions.GetCountPar(L"|"); i < count; ++i) {
                CWStr row = definitions.GetStrPar(i,L"|");
                if (!row.GetLen()) continue;
                const int id = row.GetIntPar(0,L",");
                if (id < 1 || id > MAX_BATTLE_SIDES || mapRows[id] ||
                    row.GetCountPar(L",") < 9 || !row.GetStrPar(1,L",").GetLen() ||
                    row.GetStrPar(5,L",") != L"Minimap")
                    ERROR_S2(L"Invalid BattleSides row: ", row.Get());
                mapRows[id] = i + 1;
                useSide(id);
            }
        }
    }

    m_SideCnt=builtinCount;
    for (int id = BUILTIN_BATTLE_SIDES + 1; id <= MAX_BATTLE_SIDES; ++id)
        if (used[id]) ++m_SideCnt;
	m_Side=(CMatrixSideUnit *)HAllocClear(m_SideCnt*sizeof(CMatrixSideUnit),g_MatrixHeap);
	for(int i=0;i<m_SideCnt;i++) m_Side[i].CMatrixSideUnit::CMatrixSideUnit();

    bool loaded[MAX_BATTLE_SIDES + 1] = {};
    const CWStr *overrides[MAX_BATTLE_SIDES + 1] = {};
    auto addSide = [this, &mapRows, &strategies, &fullIntelligence](int index, int id, const CWStr &name, DWORD color, DWORD minimap) {
        auto &side = m_Side[index];
        side.m_Id = id;
        side.m_Constructor->SetSide(id);
        side.m_Color = color;
        side.m_ColorMM = minimap;
        side.m_ColorTexture = nullptr;
        side.m_Name = name;
        side.m_BattleStrategy=strategies[id];
        side.m_FullBattleIntelligence=fullIntelligence[id];
        if (id == PlayerSideId()) {
            m_PlayerSide = &side;
            m_AuthoredPlayerColor = mapRows[id] != 0;
            side.InitPlayerSide();
            if (m_BattleCoalition && id == DEFAULT_BATTLE_PLAYER_SIDE && !mapRows[id]) {
                m_LegacyPlayerSideName = side.m_Name;
                side.m_Name = L"Coalition";
                side.m_PlayerName = L"Coalition";
            }
        }
    };
    auto addMapSide = [&](int index, int id) {
        CWStr row = definitions.GetStrPar(mapRows[id] - 1, L"|");
        addSide(index, id, row.GetStrPar(1,L","), ReadSideColor(row, 2), ReadSideColor(row, 6));
        if (row.GetCountPar(L",") > 9) m_Side[index].m_ArmyProfile = row.GetStrPar(9,L",");
    };
    int idx = 0;
	for(int i=0;i<bp.ParCount();i++) {
        int id = bp.ParGetName(i).GetInt();
        const CWStr &value = bp.ParGet(i);

        if (id == 0)
        {
            m_NeutralSideColor = ReadSideColor(value, 1);
            m_NeutralSideColorMM = ReadSideColor(value, 5);
            continue;
        }
		
        if (id < 1 || id > MAX_BATTLE_SIDES || id == pirateSide || loaded[id]) continue;
        loaded[id] = true;
        if (id > legacySides) {
            overrides[id] = &value;
            continue;
        }
        if (mapRows[id]) addMapSide(idx++, id);
        else addSide(idx++, id, value.GetStrPar(0,L","), ReadSideColor(value, 1), ReadSideColor(value, 5));
    }

    for (int id = 1; id <= legacySides; ++id)
        if (!loaded[id]) ERROR_S(L"Missing original battle side in Side configuration.");
    if (CBlockPar *maps = g_MatrixData->BlockGetNE(L"BattleMapSides")) {
        const wchar_t *name = mapName.Get();
        for (const wchar_t *p = name; *p; ++p)
            if (*p == L'/' || *p == L'\\') name = p + 1;
        const wchar_t *extension = wcsrchr(name, L'.');
        if (!extension) extension = name + wcslen(name);
        CWStr key(name, int(extension-name), g_MatrixHeap);
        if (CBlockPar *local = maps->BlockGetNE(key)) {
            for (int i = 0; i < local->ParCount(); ++i) {
                int id = local->ParGetName(i).GetInt();
                if (id > pirateSide && id <= MAX_BATTLE_SIDES)
                    overrides[id] = &local->ParGet(i);
            }
        }
    }
    for (int id = legacySides + 1; id <= MAX_BATTLE_SIDES; ++id) {
        if (id > builtinCount && !used[id]) continue;
        if (mapRows[id]) {
            addMapSide(idx++, id);
        } else if (const CWStr *value = overrides[id]) {
            addSide(idx++, id, value->GetStrPar(0,L","), ReadSideColor(*value, 1), ReadSideColor(*value, 5));
            if (value->GetCountPar(L",") > 8) m_Side[idx-1].m_ArmyProfile = value->GetStrPar(8,L",");
        } else if (id <= BUILTIN_BATTLE_SIDES) {
            const auto &extra = extraSides[id - legacySides - 1];
            addSide(idx++, id, CWStr(extra.name, g_MatrixHeap), extra.color, extra.minimap);
        } else {
            CWStr sideId(id, g_MatrixHeap);
            ERROR_S2(L"Map uses an undeclared battle side: ", sideId.Get());
        }
    }

}

CMatrixSideUnit *CMatrixMap::FindSideForMapAI(const CWStr &key)
{
    if (m_BattleCoalition && key == L"Coalition") return GetSideById(DEFAULT_BATTLE_PLAYER_SIDE);
    if (m_BattleCoalition && PlayerSideId() == DEFAULT_BATTLE_PLAYER_SIDE && key == m_LegacyPlayerSideName)
        return m_PlayerSide;
    if (wcsncmp(key.Get(), L"Side", 4) == 0) {
        wchar_t *end = nullptr;
        long id = wcstol(key.Get() + 4, &end, 10);
        if (end != key.Get() + 4 && !*end && id >= 1 && id <= MAX_BATTLE_SIDES) {
            for (int i = 0; i < m_SideCnt; ++i)
                if (m_Side[i].m_Id == id) return &m_Side[i];
        }
    }
    for (int i = 0; i < m_SideCnt; ++i) {
        int id = m_Side[i].m_Id;
        if (id <= legacySides || id > BUILTIN_BATTLE_SIDES) continue;
        const auto &extra = extraSides[id - legacySides - 1];
        if (key == extra.name || (extra.previousKey && key == extra.previousKey))
            return &m_Side[i];
    }
    if (CBlockPar *configured = g_MatrixData->BlockGetNE(L"Side")) {
        for (int i = 0; i < configured->ParCount(); ++i) {
            const int id = configured->ParGetName(i).GetInt();
            if (id > 0 && id <= legacySides && key == configured->ParGet(i).GetStrPar(0,L","))
                return GetSideById(id);
        }
    }
    for (int i = 0; i < m_SideCnt; ++i)
        if (key == m_Side[i].m_Name) return &m_Side[i];
    return nullptr;
}

void CMatrixMap::WaterClear()
{
    DTRACE();

    if (m_Water) 
    {
        HDelete(CMatrixWater, m_Water, g_MatrixHeap);
        m_Water = NULL;
    }
    if (m_VisWater)
    {
        HDelete(CBuf, m_VisWater, g_MatrixHeap);
        m_VisWater = NULL;
    }
    SInshorewave::MarkAllBuffersNoNeed();
}

void CMatrixMap::WaterInit()
{
    DTRACE();
    m_VisibleShore.clear();

    if (!m_Water) 
    {
        m_Water = HNew(g_MatrixHeap) CMatrixWater;
    } else
    {
        m_Water->Clear();
    }
    if (!m_VisWater) 
    {
        m_VisWater = HNew(g_MatrixHeap) CBuf(g_MatrixHeap);
    } else
    {
        m_VisWater->Clear();
    }
    m_Water->Init();

}

void CMatrixMap::BeforeDraw(void)
{
    DTRACE();

    ++m_CurFrame; // uniq number per ~500 days

    UpdateWarFog();
    m_Camera.BeforeDraw();

	CPoint p(m_Cursor.GetPos());
	//ScreenToClient(g_Wnd,&p);
	m_Camera.CalcPickVector(p, m_MouseDir);

    //{
    //    static bool start = false;
    //    static bool end = false;
    //    static D3DXVECTOR3 s,e;

    //    if (m_KeyDown && m_KeyScan == KEY_F5)
    //    {
    //        start = true;
    //        s = m_Camera.GetFrustumCenter();
    //        m_KeyDown = false;

    //        //s = D3DXVECTOR3(2946.17f, 1301.01f, 142.9f);


    //    }
    //    if (m_KeyDown && m_KeyScan == KEY_F6)
    //    {

    //        end = true;
    //        e = s + m_MouseDir * 1000;
    //        m_KeyDown = false;
    //        //e = D3DXVECTOR3(3827.65f, 1731.25f, -51.7776f);


    //    }
    //    if (start && end)
    //    {
    //        CHelper::Create(1,0)->Line(s,e);

    //        D3DXVECTOR3 hit = e;
    //        CMatrixMapStatic *ms = Trace(&hit, s, e, TRACE_ALL, NULL);

    //        if (IS_TRACE_STOP_OBJECT(ms))
    //            ms->SetTerainColor(0xFF00FF00);
    //        
    //        CHelper::Create(1,0)->Line(hit-D3DXVECTOR3(0,0,100),hit+D3DXVECTOR3(0,0,100));
    //        
    //        //CMatrixCannon *ca = (CMatrixCannon *)0x04d58d60;
    //        //CVectorObjectAnim * o = ca->m_Unit[1].m_Graph;
    //        //
    //        //SVOGeometrySimple *gs = o->VO()->GetGS();

    //        //D3DXVECTOR3 gsc = gs->m_AsIs.m_Center;
    //        //D3DXVec3TransformCoord(&gsc, &gsc, &ca->m_Unit[1].m_Matrix);


    //        //CHelper::Create(1,0)->Line(gsc-D3DXVECTOR3(0,0,100),gsc+D3DXVECTOR3(0,0,100));
    //        //CHelper::Create(1,0)->Line(gsc-D3DXVECTOR3(0,100,0),gsc+D3DXVECTOR3(0,100,0));
    //        //CHelper::Create(1,0)->Line(gsc-D3DXVECTOR3(100,0,0),gsc+D3DXVECTOR3(100, 0,0));


    //    }
    //}

    //TAKT_BEGIN();
    m_TraceStopObj = Trace(&m_TraceStopPos, m_Camera.GetFrustumCenter(), m_Camera.GetFrustumCenter() + (m_MouseDir * 10000.0f), TRACE_ALL | TRACE_PLAYER_VIEW, g_MatrixMap->GetPlayerSide()->GetArcadedObject());
    if (IS_TRACE_STOP_OBJECT(m_TraceStopObj))
    {
        if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_BUILDING)
        {
            ((CMatrixBuilding *)m_TraceStopObj)->ShowHitpoint();
        } else
        if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_ROBOTAI)
        {
            ((CMatrixRobotAI *)m_TraceStopObj)->ShowHitpoint();
        } else
        if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_CANNON)
        {
            ((CMatrixCannon *)m_TraceStopObj)->ShowHitpoint();

            //for (int i=0;i<m_TraceStopObj->GetGroupCnt();++i)
            //{
            //    CMatrixMapGroup *g =  m_TraceStopObj->GetGroup(i);
            //    g->DrawBBox();

            //    m_DI.T(L"Group"+CWStr(i), CWStr(g->GetPos0().x) + L", " + CWStr(g->GetPos0().y));
            //}


        } else
        if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_FLYER)
        {
            ((CMatrixFlyer *)m_TraceStopObj)->ShowHitpoint();
        }
    


#ifdef _DEBUG
        if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_MAPOBJECT) m_DI.T(L"Under cursor", L"Mesh",1000);
        else if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_ROBOTAI) {
            m_DI.T(L"Under cursor", CWStr().Format(L"Robot <b=16><u>   S<b=10><i> T<i> G<i>",DWORD(m_TraceStopObj),m_TraceStopObj->GetSide(),((CMatrixRobotAI *)m_TraceStopObj)->GetTeam(),((CMatrixRobotAI *)m_TraceStopObj)->GetGroupLogic()).Get(),1000);
        }
        else if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_CANNON) m_DI.T(L"Under cursor", L"Cannon",1000);
        else if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_BUILDING)
        {
            
            m_DI.T(L"Under cursor", CWStr(L"Building: 0x", g_CacheHeap).AddHex((void *)m_TraceStopObj).Get(),1000);
        }
        else if (m_TraceStopObj->GetObjectType() == OBJECT_TYPE_FLYER) m_DI.T(L"Under cursor", L"Flyer",1000);
#endif
    }

    //flyer
    CMatrixSideUnit *player_side = GetPlayerSide();

    //CDText::T("sel", CStr(player_side->m_CurrSel));
    //if(player_side->IsArcadeMode() &&  player_side->GetArcadedObject()->GetObjectType() == OBJECT_TYPE_FLYER && (GetAsyncKeyState(g_Config.m_KeyActions[KA_AUTO]) & 0x8000)==0x8000 && g_IFaceList->m_InFocus != INTERFACE)
    //{
    //    CMatrixFlyer * fl = (CMatrixFlyer *)player_side->GetArcadedObject();

    //    SPlane hp;
    //    hp.BuildFromPointNormal(hp, fl->GetPos(), D3DXVECTOR3(0,0,1));

    //    float t = 0;
    //    bool hit = hp.FindIntersect(m_Camera.GetFrustumCenter(), vdir, t);
    //    if (hit)
    //    {
    //        fl->SetTarget(D3DXVECTOR2(m_Camera.GetFrustumCenter().x + vdir.x * t,  m_Camera.GetFrustumCenter().y + vdir.y * t));

    //        CMatrixSideUnit *player_side = GetPlayerSide();
    //        //if (player_side->HasFlyer()) player_side->Select(HELICOPTER, NULL);

    //        //D3DXVECTOR3 p = m_Camera.GetFrustumCenter() + vdir * t;
    //        //CHelper::Create(1,0)->Line(p, p + D3DXVECTOR3(0,0,-100));
    //    }

    //    //player_side->GetFlyer()->SetTarget(D3DXVECTOR2(m_TraceStopPos.x, m_TraceStopPos.y));
    //}

#ifdef _DEBUG

    if(player_side->m_ActiveObject != m_TraceStopObj && player_side->m_ActiveObject && player_side->m_ActiveObject->GetObjectType() == OBJECT_TYPE_FLYER && (GetAsyncKeyState(g_Config.m_KeyActions[KA_AUTO]) & 0x8000)==0x8000 && g_IFaceList->m_InFocus != INTERFACE)
    {
        CMatrixFlyer * fl = (CMatrixFlyer *)player_side->m_ActiveObject;

        SPlane hp;
        hp.BuildFromPointNormal(hp, fl->GetPos(), D3DXVECTOR3(0,0,1));

        float t = 0;
        bool hit = hp.FindIntersect(m_Camera.GetFrustumCenter(), m_MouseDir, t);
        if (hit)
        {
            fl->SetTarget(D3DXVECTOR2(m_Camera.GetFrustumCenter().x + m_MouseDir.x * t,  m_Camera.GetFrustumCenter().y + m_MouseDir.y * t));

            CMatrixSideUnit *player_side = GetPlayerSide();
            //if (player_side->HasFlyer()) player_side->Select(HELICOPTER, NULL);

            //D3DXVECTOR3 p = m_Camera.GetFrustumCenter() + vdir * t;
            //CHelper::Create(1,0)->Line(p, p + D3DXVECTOR3(0,0,-100));
        }

        //player_side->GetFlyer()->SetTarget(D3DXVECTOR2(m_TraceStopPos.x, m_TraceStopPos.y));
    }

#endif

    //CDText::T("t", CStr(int(m_TraceStopObj)));

    //if (m_KeyDown && m_KeyScan == KEY_PGDN) {m_KeyDown = false; m_Minimap.SetOutParams(m_Minimap.GetScale() * 0.8f);}
    //if (m_KeyDown && m_KeyScan == KEY_PGUP) {m_KeyDown = false; m_Minimap.SetOutParams(m_Minimap.GetScale() * 1.25f);}

    //static float angle = 0;
    //if (m_KeyDown && m_KeyScan == KEY_PGDN) {m_KeyDown = false; angle += 0.01f;}
    //if (m_KeyDown && m_KeyScan == KEY_PGUP) {m_KeyDown = false; angle -= 0.01f;}

    //m_Minimap.SetAngle(angle);

    m_Minimap.SetOutParams(D3DXVECTOR2(m_Camera.GetXYStrategy().x, m_Camera.GetXYStrategy().y));
//#ifdef MINIMAP_SUPPORT_ROTATION
//    m_Minimap.SetAngle(-m_Camera.GetAngleZ());
//#endif

//#ifdef _DEBUG
//    if (IS_TRACE_STOP_OBJECT(m_TraceStopObj) && m_TraceStopObj->GetObjectType() == OBJECT_TYPE_MAPOBJECT)
//    {
//        int t = ((CMatrixMapObject *)m_TraceStopObj)->m_BurnTexVis;
//        m_TraceStopObj->Damage(WEAPON_PLASMA, D3DXVECTOR3(0,0,0), D3DXVECTOR3(0,0,0));
//
//        if (m_KeyDown && m_KeyScan == KEY_PGDN) {m_KeyDown = false; t -= 1;}
//        if (m_KeyDown && m_KeyScan == KEY_PGUP) {m_KeyDown = false; t += 1;}
//
//        CDText::T("v", CStr(t));
//
//        ((CMatrixMapObject *)m_TraceStopObj)->m_BurnTexVis = (BYTE)(t&255);
//
//    }
//#endif

    //D3DXVECTOR3 out;
    //if (TraceLand(&out, m_Camera.GetFrustumCenter() + D3DXVECTOR3(0,100,0), m_MouseDir))
    //{
    //    CHelper::Create(1,0)->Line(m_Camera.GetFrustumCenter() + D3DXVECTOR3(0,100,0),out);
    //    CHelper::Create(1,0)->Line(out - D3DXVECTOR3(0,0,100),out + D3DXVECTOR3(0,0,100));

    //}

    //D3DXVECTOR3 p0, p1;
    //p0 = m_TraceStopPos;
    //p0.z = GetZ(p0.x, p0.y);
    //GetNormal(&p1, p0.x, p0.y);
    ////p1 = p0 + p1*50;
    //p1 = p0 + p1*100;

    //D3DXVECTOR3 p0 = m_TraceStopPos;
    //CHelper::Create(1,0)->Line(p0 - D3DXVECTOR3(0,0,100),p0 + D3DXVECTOR3(0,0,100));
    //CHelper::Create(1,0)->Line(p0 - D3DXVECTOR3(0,100,0),p0 + D3DXVECTOR3(0,100,0));
    //CHelper::Create(1,0)->Line(p0 - D3DXVECTOR3(100,0,0),p0 + D3DXVECTOR3(100,0,0));


    //static CMatrixEffectPointLight *pl = NULL;
    //if (pl == NULL)
    //{
    //    pl = (CMatrixEffectPointLight *)CMatrixEffect::CreatePointLight(p1, 100, 0xFFFFFF00, true);
    //} else
    //{
    //    pl->SetPos(p1);
    //}


    //int ux = int(p0.x / GLOBAL_SCALE);
    //int uy = int(p0.y / GLOBAL_SCALE);
    //SMatrixMapUnit *mu = UnitGetTest(ux,uy);

    //CHelper::Create(1,0)->BoundBox(D3DXVECTOR3(ux*GLOBAL_SCALE,uy*GLOBAL_SCALE,0), D3DXVECTOR3((ux+1)*GLOBAL_SCALE,(uy+1)*GLOBAL_SCALE,10));

    //if (mu)
    //{
    //    CWStr str;
    //    if (mu->IsBridge()) str += L"Bridge,";
    //    if (mu->IsFlat()) str += L"Flat,";
    //    if (mu->IsInshore()) str += L"Inshore,";
    //    if (mu->IsWater()) str += L"Water,";
    //    if (mu->IsLand()) str += L"Land,";
    //    str += L"ok";
    //    m_DI.T(L"Unit type", str.Get());

    //}

    //CDText::T("tracez",CStr(p0.z));
    
    //TAKT_END("Trace");

    //int gx = int(m_TraceStopPos.x / (GLOBAL_SCALE*MATRIX_MAP_GROUP_SIZE));
    //int gy = int(m_TraceStopPos.y / (GLOBAL_SCALE*MATRIX_MAP_GROUP_SIZE));

    //m_DI.T(L"group", CWStr(gx) + L"," + CWStr(gy));
    //GetGroupByIndex(gx,gy)->DrawBBox();


/*
    D3DXVECTOR3 p0 = GetPlayerSide()->m_HelicopterPos;
    D3DXVECTOR3 p1;
    Trace(&p1, p0, p0 + ((m_TraceStopPos-p0)*5), TRACE_ALL, TRACE_STOP_FLYER);

    CHelper::Create(1,0)->Line(p0, p1);
    CHelper::Create(1,0)->Line(p1, p1 + D3DXVECTOR3(0,0,100));
*/


    CalcMapGroupVisibility();

    BeforeDrawLandscape();
    if (CTerSurface::IsSurfacesPresent()) BeforeDrawLandscapeSurfaces();

    // build objects sort array

    CMatrixMapStatic::SortBegin();
    m_VisibleShore.clear();

	int cnt = m_VisibleGroupsCount;
	CMatrixMapGroup * * md=m_VisibleGroups;
	while((cnt--)>0)
    {
        if (*(md) != NULL)
        {
            auto *group = *md;
            group->SortObjects(m_Camera.GetViewMatrix());
            if (group->HasWater() || group->GetWaterAlpha()) m_VisibleShore.push_back(group);
        }
        ++md;
	}

    for (int od = 0; od<m_AD_Obj_cnt; ++od)
    {
        m_AD_Obj[od]->Sort(m_Camera.GetViewMatrix());
        if(m_AD_Obj[od]->GetObjectType() == OBJECT_TYPE_FLYER)
        {
            if (((CMatrixFlyer *)m_AD_Obj[od])->CarryingRobot())
            {
                ((CMatrixFlyer *)m_AD_Obj[od])->GetCarryingRobot()->Sort(m_Camera.GetViewMatrix());
            }
        }
    }

    CMatrixMapStatic::SortFinish();

    if ( FLAG(m_Flags, MMFLAG_NEEDRECALCTER) )
    {
        CMatrixMapStatic::SortEndRecalcTerainColor(); RESETFLAG(m_Flags, MMFLAG_NEEDRECALCTER);
    }

    if (FLAG(g_Config.m_DIFlags, DI_VISOBJ)) m_DI.T(L"Visible objects", CWStr(CMatrixMapStatic::GetVisObjCnt(), g_MatrixHeap));

    CMatrixMapStatic::SortEndBeforeDraw();
    PrepareWarFogStructures();
    PrepareBattleScene();

    // cannon for build before draw
    //player_side = GetPlayerSide();
    if(player_side->m_CannonForBuild.m_Cannon)
    {
        if(g_IFaceList->m_InFocus == UNKNOWN)
        {
            player_side->m_CannonForBuild.m_Cannon->SetVisible(true);
            player_side->m_CannonForBuild.m_Cannon->BeforeDraw();
        } else
        {
            player_side->m_CannonForBuild.m_Cannon->SetVisible(false);
        }
    }

    //CVectorObject::m_VB->PrepareAll();

    m_Minimap.BeforeDraw();

    CBillboard::BeforeDraw();
    for (PCMatrixEffect e = m_EffectsFirst; e != NULL; e = e->m_Next)
    {
        e->BeforeDraw();
    }
    CMatrixProgressBar::BeforeDrawAll();
    if (m_VisWater->Len() || !m_VisibleShore.empty())
        m_Water->BeforeDraw(g_Config.m_ReflectiveWater);

    g_IFaceList->BeforeRender();
}

bool  CMatrixMap::CalcVectorToLandscape(const D3DXVECTOR2 &pos, D3DXVECTOR2 &dir)
{
    const float maxrad = GLOBAL_SCALE * 5;
    const float minrad = GLOBAL_SCALE * 5;
    const float radstep = GLOBAL_SCALE;

    dir.x = 0;
    dir.y = 0;

    const float up_level = 0.0f;
    const float down_level = -20.1f;


    float zz;

    for (float r = minrad; r<=maxrad; r+= radstep)
    {
        float astep = float(INVERT(r * GLOBAL_SCALE));
        for (float a = 0; a < M_PI_MUL(2); a += astep)
        {
            float ca = TableCos(a);
            float sa = TableSin(a);

            float x = pos.x + r * ca;
            float y = pos.y + r * sa;

            float z = GetZ(x,y);

            if (z < down_level) zz = 0;
            else
                if (z > up_level) zz = 1;
                else
                    zz = ((z-down_level)/(up_level-down_level));

            dir += zz * D3DXVECTOR2(ca, sa);
        }
    }

    if (dir.x == 0 && dir.y == 0)
    {
        return false;
    }

    D3DXVec2Normalize(&dir, &dir);
    return true;
}

//#include <stdio.h>

void CMatrixMap::BeforeDrawLandscape(bool all)
{
    DTRACE();

    CMatrixMapGroup::BeforeDrawAll();
    if (m_Macrotexture) m_Macrotexture->Prepare();

	int cnt;
	CMatrixMapGroup * * md;

    if (all)
    {
	    cnt = m_GroupSize.x*m_GroupSize.y;
	    md = m_Group;
    } else
    {
	    cnt = m_VisibleGroupsCount;
	    md = m_VisibleGroups;
    }

	while(cnt>0)
    {
        if (*md) (*md)->BeforeDraw();
        md++;
		cnt--;
    }
}

void CMatrixMap::BeforeDrawLandscapeSurfaces(bool all)
{
    DTRACE();

    CTerSurface::BeforeDrawAll();
    if (m_Macrotexture) m_Macrotexture->Prepare();

	int cnt;
	CMatrixMapGroup * * md;

    if (all)
    {
	    cnt = m_GroupSize.x*m_GroupSize.y;
	    md = m_Group;
    } else
    {
	    cnt = m_VisibleGroupsCount;
	    md = m_VisibleGroups;
    }

	while(cnt>0)
    {
        if ((*md)) (*md)->BeforeDrawSurfaces();
        md++;
		cnt--;
    }
}


void CMatrixMap::DrawLandscapeSurfaces(bool all)
{
    DTRACE();

    const float bias = g_Sampler.SmoothMipBias(m_BiasTer, all ? 0.f : m_Camera.FarMipBlend());
    for(int i=0;i<8;i++)
    {
        ASSERT_DX(g_Sampler.SetMipBias(i, bias));
	    ASSERT_DX(g_Sampler.SetState(i,D3DSAMP_MAGFILTER,		D3DTEXF_LINEAR));
	    ASSERT_DX(g_Sampler.SetState(i,D3DSAMP_MINFILTER,		D3DTEXF_LINEAR));
        ASSERT_DX(g_Sampler.SetState(i,D3DSAMP_MIPFILTER,		D3DTEXF_LINEAR));
    }

	//ASSERT_DX(g_D3DD->SetTransform(D3DTS_WORLD,&GetIdentityMatrix()));

	//int cnt;
	//CMatrixMapGroup * * md;

 //   if (all)
 //   {
	//    cnt = m_GroupSize.x*m_GroupSize.y;
	//    md = m_Group;
 //   } else
 //   {
	//    cnt = m_VisibleGroupsCount;
	//    md = m_VisibleGroups;
 //   }
	//while(cnt>0)
 //   {
 //       if (*md) (*md)->DrawSurfaces();
 //       md++;
	//	cnt--;
 //   }

    CTerSurface::DrawAll();

}

void CMatrixMap::DrawLandscape(bool all)
{
    DTRACE();

#ifdef _DEBUG
    CDText::T("land_dp_calls", CStr(CMatrixMapGroup::m_DPCalls));
    CMatrixMapGroup::m_DPCalls = 0;
#endif

    const float bias = g_Sampler.SmoothMipBias(m_BiasTer, all ? 0.f : m_Camera.FarMipBlend());
    ASSERT_DX(g_Sampler.SetMipBias(0, bias));
    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MAGFILTER,D3DTEXF_LINEAR));
    ASSERT_DX(g_Sampler.SetState(0, D3DSAMP_MINFILTER,
        !all && g_Sampler.HasTerrainAnisotropy() ? D3DTEXF_LINEAR : D3DTEXF_POINT));
    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MIPFILTER,D3DTEXF_LINEAR));


	//ASSERT_DX(g_D3DD->SetTransform(D3DTS_WORLD,&GetIdentityMatrix()));

    const HRESULT result = g_D3DD->SetFVF(MATRIX_MAP_BOTTOM_VERTEX_FORMAT);
    if (FAILED(result))
    {
        ReportRenderFailure(L"Terrain.SetFVF", result);
        return;
    }
    ASSERT_DX(g_D3DD->SetRenderState( D3DRS_LIGHTING, FALSE));

	int cnt;
	CMatrixMapGroup * * md;

    if (all)
    {
	    cnt = m_GroupSize.x*m_GroupSize.y;
	    md = m_Group;
	    while(cnt>0)
        {
            if ((*md)) (*md)->Draw();
            md++;
		    cnt--;
        }

    } else
    {
	    cnt = m_VisibleGroupsCount;
	    md = m_VisibleGroups;
	    while(cnt>0)
        {
            (*md)->Draw();

            ///*
    #if DRAW_LANDSCAPE_SETKA == 1
            CHelper::Create(1,0)->Line(D3DXVECTOR3((*md)->GetPos0().x,(*md)->GetPos0().y,10.0f),
                    D3DXVECTOR3((*md)->GetPos0().x,(*md)->GetPos1().y,10.0f),
                    0xFFFF0000, 0xFFFF0000);

            CHelper::Create(1,0)->Line(D3DXVECTOR3((*md)->GetPos0().x,(*md)->GetPos1().y,10.0f),
                    D3DXVECTOR3((*md)->GetPos1().x,(*md)->GetPos1().y,10.0f),
                    0xFFFF0000, 0xFFFF0000);

            CHelper::Create(1,0)->Line(D3DXVECTOR3((*md)->GetPos1().x,(*md)->GetPos1().y,10.0f),
                    D3DXVECTOR3((*md)->GetPos1().x,(*md)->GetPos0().y,10.0f),
                    0xFFFF0000, 0xFFFF0000);
        
            CHelper::Create(1,0)->Line(D3DXVECTOR3((*md)->GetPos1().x,(*md)->GetPos0().y,10.0f),
                    D3DXVECTOR3((*md)->GetPos0().x,(*md)->GetPos0().y,10.0f),
                    0xFFFF0000, 0xFFFF0000);

            //*/
    #endif


            md++;
		    cnt--;
	    }

    }

/*
    for (int x = 0; x < m_Size.x; ++x)
        for (int y = 0; y < m_Size.y; ++y)
        {
            D3DXVECTOR3 p0(x * GLOBAL_SCALE, y*GLOBAL_SCALE, 30);
            D3DXVECTOR3 p1((x+1) * GLOBAL_SCALE, y*GLOBAL_SCALE, 30);
            D3DXVECTOR3 p2((x+1) * GLOBAL_SCALE, (y+1)*GLOBAL_SCALE, 30);
            SMatrixMapUnit *mu = UnitGet(x,y);
            if (mu->IsBridge())
            {   
                CHelper::Create(1,0)->Triangle(p0,p1,p2,0xFFFF0000);

            } else
            {
                //CHelper::Create(1,0)->Triangle(p0,p1,p2,0xFF0000FF);
            }
        }
*/
}

namespace
{
    class ScopedModelFillLight
    {
        D3DLIGHT9 previous{};
        BOOL wasEnabled = FALSE;
        bool restore = false;
        static constexpr DWORD Slot = 1;
    public:
        explicit ScopedModelFillLight(const CMatrixMap &map)
        {
            if (!g_Config.m_FillLighting || g_D3DDCaps.MaxActiveLights < 2) return;
            g_D3DD->GetLightEnable(Slot, &wasEnabled);
            if (FAILED(g_D3DD->GetLight(Slot, &previous)) && wasEnabled) return;

            const DWORD key = map.m_LightMainColorObj, ambient = map.m_AmbientColorObj;
            D3DLIGHT9 light{};
            light.Type = D3DLIGHT_DIRECTIONAL;
            light.Diffuse = {
                0.16f * GetColorR(key) + 0.09f * GetColorR(ambient),
                0.16f * GetColorG(key) + 0.09f * GetColorG(ambient),
                0.16f * GetColorB(key) + 0.09f * GetColorB(ambient), 1.f
            };
            const auto &sun = map.m_LightMain;
            D3DXVECTOR3 direction(-sun.x, -sun.y, -0.48f);
            if (sun.x * sun.x + sun.y * sun.y < 0.02f) direction.x = -0.8f;
            D3DXVec3Normalize(&direction, &direction);
            light.Direction = direction;
            restore = SUCCEEDED(g_D3DD->SetLight(Slot, &light));
            if (restore) g_D3DD->LightEnable(Slot, TRUE);
        }

        ~ScopedModelFillLight()
        {
            if (!restore) return;
            if (previous.Type) g_D3DD->SetLight(Slot, &previous);
            g_D3DD->LightEnable(Slot, wasEnabled);
        }
    };
}

void CMatrixMap::DrawObjects(void)
{
    DTRACE();
    const RenderModelProfilePass profile;


	//ASSERT_DX(g_D3DD->SetTextureStageState(1,D3DTSS_TEXCOORDINDEX,0));
	//ASSERT_DX(g_D3DD->SetTextureStageState(2,D3DTSS_COLOROP,D3DTOP_DISABLE));

    CVectorObject::DrawBegin();
    const float mipBlend = m_Camera.FarMipBlend();
    const CMatrixSampleStateManager::ModelPass samplerPass(g_Sampler, mipBlend);

    //if (m_KeyScan != KEY_L || m_KeyDown == false)


	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_LIGHTING, TRUE));

    ASSERT_DX(g_D3DD->SetRenderState( D3DRS_AMBIENT, m_AmbientColorObj ));
	ASSERT_DX(g_D3DD->SetRenderState( D3DRS_TEXTUREFACTOR, 0xFFFFFFFF));

 //   ASSERT_DX(g_D3DD->SetRenderState( D3DRS_TEXTUREFACTOR, m_AmbientColorObj ));
	//ASSERT_DX(g_D3DD->SetRenderState( D3DRS_AMBIENT, 0xFFFFFFFF));

    ASSERT_DX(g_Sampler.SetModelMipBias(m_BiasRobots));
    const float otherSamplerBias = g_Sampler.SmoothMipBias(m_BiasRobots, mipBlend);
    for(int i=0;i<8;i++)
    {
        if (i >= 4) ASSERT_DX(g_Sampler.SetMipBias(i, otherSamplerBias));
	    ASSERT_DX(g_Sampler.SetState(i,D3DSAMP_MAGFILTER,		D3DTEXF_LINEAR));
	    ASSERT_DX(g_Sampler.SetState(i,D3DSAMP_MINFILTER,		D3DTEXF_LINEAR));
        ASSERT_DX(g_Sampler.SetState(i,D3DSAMP_MIPFILTER,		D3DTEXF_LINEAR));

    }

    
    // draw all objects
    DrawBattleScene();
    const ScopedTextureStageOps textureStageOps;
    {
        const ScopedModelFillLight fill(*this);
        CMatrixMapStatic::SortEndDraw();
        DrawWarFogStructures();
    }

    // draw cannon for build

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_LIGHTING, FALSE));

    CMatrixSideUnit* player_side = GetPlayerSide();
    if(player_side->m_CannonForBuild.m_Cannon)
    {
        if (player_side->m_CannonForBuild.m_Cannon->IsVisible())
        {
            if (g_RenderModelProfile) SetRenderModelProfileObjectType(OBJECT_TYPE_CANNON);
            player_side->m_CannonForBuild.m_Cannon->Draw();
        }
    }

    CVectorObject::DrawEnd();
}

void CMatrixMap::DrawWater(void)
{
    DTRACE();
    const int openCount = m_VisWater->Len() / sizeof(D3DXVECTOR2);
    const int shoreCount = static_cast<int>(m_VisibleShore.size());
    if (!openCount && !shoreCount) return;

    //g_D3DD->SetRenderState( D3DRS_NORMALIZENORMALS,  TRUE );

	//g_D3DD->SetMaterial(&mtrl );
	//g_D3DD->SetRenderState(D3DRS_SPECULARMATERIALSOURCE, D3DMCS_MATERIAL);
    //g_D3DD->SetRenderState(D3DRS_SPECULARMATERIALSOURCE, D3DMCS_COLOR1);
    
    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MAGFILTER,D3DTEXF_LINEAR));
    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MINFILTER,D3DTEXF_LINEAR));
    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MIPFILTER,D3DTEXF_LINEAR));


    for(int i=0;i<4;i++)
    {
        ASSERT_DX(g_D3DD->SetSamplerState(i,D3DSAMP_MIPMAPLODBIAS,		*((LPDWORD) (&m_BiasWater))));

        ASSERT_DX(g_D3DD->SetSamplerState(i, D3DSAMP_ADDRESSU,  D3DTADDRESS_WRAP));
        ASSERT_DX(g_D3DD->SetSamplerState(i, D3DSAMP_ADDRESSV,  D3DTADDRESS_WRAP));

    }

    D3DXMATRIX m = this->GetIdentityMatrix();

   
    m._11 *= GLOBAL_SCALE * (float)(MAP_GROUP_SIZE) / (float)(WATER_SIZE);
    m._22 *= GLOBAL_SCALE * (float)(MAP_GROUP_SIZE) / (float)(WATER_SIZE);
    m._33 *= GLOBAL_SCALE * (float)(MAP_GROUP_SIZE) / (float)(WATER_SIZE);
    m._43 = WATER_LEVEL;


    if (!g_Config.m_ReflectiveWater ||
        !m_Water->DrawReflective(m, m_VisibleShore.data(), shoreCount,
                                 m_VisWater->Buff<D3DXVECTOR2>(), openCount))
    {
        if (shoreCount) m_Water->DrawMaskedGroups(m, m_VisibleShore.data(), shoreCount);

        for (int curpass = 0; openCount && curpass < g_Render->m_WaterPassSolid && m_Water->BindMesh(); ++curpass)
        {
            if (!g_Render->m_WaterSolid(m_Water->m_WaterTex1, m_Water->m_WaterTex2, curpass)) break;

            D3DXVECTOR2 *bp = m_VisWater->Buff<D3DXVECTOR2>();
            D3DXVECTOR2 *ep = m_VisWater->BuffEnd<D3DXVECTOR2>();

            while(bp < ep)
            {
                m._41 = bp->x;
                m._42 = bp->y;
                m_Water->Draw(m);

                ++bp;
            }
        }

        g_Render->m_WaterClearSolid();
    }

    //g_D3DD->SetRenderState( D3DRS_NORMALIZENORMALS,  FALSE );

    if (shoreCount && SInshorewave::DrawBegin())
    {
        for (auto *group : m_VisibleShore)
            if (group->HasWater()) group->DrawInshorewaves();
        SInshorewave::DrawEnd();
    }

}

void CMatrixMap::DrawShadowsProjFast(void)
{
    DTRACE();

    if (!CVOShadowProj::BeforeRenderAll()) return;

	//g_D3DD->SetRenderState(D3DRS_ALPHATESTENABLE,		TRUE);
	g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,		TRUE);

    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_SRCBLEND,D3DBLEND_SRCALPHA));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_DESTBLEND,D3DBLEND_INVSRCALPHA));

	g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR,			m_ShadowColor);

    SetColorOpSelect(0, D3DTA_TFACTOR);
    SetAlphaOpAnyOrder(0, D3DTOP_MODULATE, D3DTA_TEXTURE, D3DTA_TFACTOR);
    SetColorOpDisable(1);
    

	ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MAGFILTER,		D3DTEXF_LINEAR));
	ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MINFILTER,		D3DTEXF_LINEAR));
    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MIPFILTER,		D3DTEXF_NONE));

	g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,FALSE);

	ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSU,			D3DTADDRESS_CLAMP));
	ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSV,			D3DTADDRESS_CLAMP));

    CMatrixMapStatic::SortEndDrawShadowProj();
	int cnt = m_VisibleGroupsCount;
	CMatrixMapGroup **md = m_VisibleGroups;
	while(cnt>0)
    {
        if (*md) (*md)->DrawShadowProj();
        md++;
		cnt--;
	}

	//g_D3DD->SetRenderState(D3DRS_ALPHATESTENABLE,		FALSE);
	g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,		FALSE);

	g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,TRUE);

	ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSU,			D3DTADDRESS_WRAP));
	ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSV,			D3DTADDRESS_WRAP));
}

void CMatrixMap::DrawShadows(void)
{
    DTRACE();
    if (!IS_VB(m_ShadowVB)) return;

    CVOShadowStencil::BeforeRenderAll();

	ASSERT_DX(g_D3DD->SetTransform(D3DTS_WORLD,&GetIdentityMatrix()));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,	FALSE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILENABLE,	TRUE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_SHADEMODE,		D3DSHADE_FLAT));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILFUNC,		D3DCMP_ALWAYS ));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILZFAIL,	D3DSTENCILOP_KEEP ));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILFAIL,		D3DSTENCILOP_KEEP ));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILREF,		0x1));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILMASK,		0xffffffff));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILWRITEMASK,0xffffffff));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILPASS,		D3DSTENCILOP_INCR));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,	TRUE ));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_SRCBLEND,			D3DBLEND_ZERO ));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_DESTBLEND,			D3DBLEND_ONE ));

	if(g_D3DDCaps.StencilCaps & D3DSTENCILCAPS_TWOSIDED)
    {
		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_TWOSIDEDSTENCILMODE,	TRUE));
		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CCW_STENCILFUNC,		D3DCMP_ALWAYS ));
		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CCW_STENCILZFAIL,	D3DSTENCILOP_KEEP ));
		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CCW_STENCILFAIL,		D3DSTENCILOP_KEEP ));
		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CCW_STENCILPASS,		D3DSTENCILOP_DECR ));

		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CULLMODE,			D3DCULL_NONE));

        CMatrixMapStatic::SortEndDrawShadowStencil();

		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_TWOSIDEDSTENCILMODE,	FALSE));
	} else {


        CMatrixMapStatic::SortEndDrawShadowStencil();

		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CULLMODE,			D3DCULL_CW ));
		ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILPASS,			D3DSTENCILOP_DECR ));

        CMatrixMapStatic::SortEndDrawShadowStencil();
        
	}
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_CULLMODE,			D3DCULL_CCW));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILPASS,			D3DSTENCILOP_INCR));

#ifdef RENDER_PROJ_SHADOWS_IN_STENCIL_PASS
    if (!g_Config.m_SoftShadows)
    {
        // Shadow proj


    ASSERT_DX(g_D3DD->SetTransform(D3DTS_WORLD,&GetIdentityMatrix()));

    ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSU,			D3DTADDRESS_CLAMP));
    ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSV,			D3DTADDRESS_CLAMP));

    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHATESTENABLE,			TRUE));
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHAFUNC, 			    D3DCMP_GREATEREQUAL));
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHAREF,			    0x8 ));

    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILFUNC,		D3DCMP_ALWAYS ));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILZFAIL,	D3DSTENCILOP_KEEP ));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILFAIL,		D3DSTENCILOP_KEEP ));

    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILREF,		0x1));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILMASK,		0xffffffff));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILWRITEMASK,0xffffffff));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILPASS,		D3DSTENCILOP_REPLACE));


        SetColorOpSelect(0, D3DTA_TEXTURE);
        SetAlphaOpSelect(0, D3DTA_TEXTURE);
        SetColorOpDisable(1);

        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_COLORWRITEENABLE, 0x0));

        if (CVOShadowProj::BeforeRenderAll())
        {
            CMatrixMapStatic::SortEndDrawShadowProj();
            for (int i = 0; i < m_VisibleGroupsCount; ++i)
                if (m_VisibleGroups[i]) m_VisibleGroups[i]->DrawShadowProj();
        }

        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_COLORWRITEENABLE, 0xF));

    ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSU,			D3DTADDRESS_WRAP));
    ASSERT_DX(g_D3DD->SetSamplerState(0,D3DSAMP_ADDRESSV,			D3DTADDRESS_WRAP));

    ASSERT_DX(g_D3DD->SetTexture(0,NULL));
    }
#endif

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILPASS,			D3DSTENCILOP_DECR ));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_SHADEMODE,			D3DSHADE_GOURAUD));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILENABLE,		FALSE));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,				D3DZB_FALSE ));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,		FALSE));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILENABLE,		TRUE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_SRCBLEND,			D3DBLEND_SRCALPHA));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_DESTBLEND,			D3DBLEND_INVSRCALPHA));

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR,		0xC0C0C0C0/* 0xffffffff*/));

    SetColorOpAnyOrder(0, D3DTOP_MODULATE, D3DTA_DIFFUSE, D3DTA_TFACTOR);
    SetAlphaOpAnyOrder(0, D3DTOP_MODULATE, D3DTA_DIFFUSE, D3DTA_TFACTOR);
    SetColorOpDisable(1);

	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILREF,			0x1));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILFUNC,			D3DCMP_LESSEQUAL));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILPASS,			D3DSTENCILOP_KEEP));

	ASSERT_DX(g_D3DD->SetFVF(D3DFVF_XYZRHW|D3DFVF_DIFFUSE));
    ASSERT_DX(g_D3DD->SetStreamSource( 0, GET_VB(m_ShadowVB), 0, sizeof(SShadowRectVertex) ));
    ASSERT_DX(RenderDrawDevice()->DrawPrimitive( D3DPT_TRIANGLESTRIP, 0, 2 ));


	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,				D3DZB_TRUE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,		TRUE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_STENCILENABLE,		FALSE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,	FALSE));
	ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHATESTENABLE,		FALSE));
}

void CMatrixMap::DrawEffects(void)
{
    DTRACE();


    CMatrixEffect::DrawBegin();

    //CSortable::SortBegin();

    for (PCMatrixEffect e = m_EffectsFirst; e != NULL; e = e->m_Next)
    {
        e->Draw();

    } 

    ASSERT_DX(g_D3DD->SetTransform(D3DTS_WORLD,&GetIdentityMatrix()));
    CBillboard::SortEndDraw(m_Camera.GetViewInversedMatrix(),m_Camera.GetFrustumCenter());
    CMatrixEffect::DrawEnd();
}

namespace
{
    constexpr int WarFogCell = 2;
}

void CMatrixMap::ResetWarFog()
{
    ClearWarFogMemory();
    m_WarFogLastUpdate = -1000;
    m_WarFogVisible.clear();
    m_WarFogWidth = m_WarFogRadius > 0 ? (m_Size.x + WarFogCell - 1) / WarFogCell : 0;
    m_WarFogHeight = m_WarFogRadius > 0 ? (m_Size.y + WarFogCell - 1) / WarFogCell : 0;
    m_WarFog.assign(size_t(m_WarFogWidth) * m_WarFogHeight, 0);
}

BYTE CMatrixMap::WarFogAt(float worldX, float worldY) const
{
    if (m_WarFog.empty()) return 2;
    const int x = int(floorf(worldX / (GLOBAL_SCALE * WarFogCell)));
    const int y = int(floorf(worldY / (GLOBAL_SCALE * WarFogCell)));
    return x >= 0 && y >= 0 && x < m_WarFogWidth && y < m_WarFogHeight
        ? m_WarFog[y * m_WarFogWidth + x] : 0;
}

bool CMatrixMap::PlayerFactionCanSee(const CMatrixMapStatic *object) const
{
    if (m_WarFog.empty()) return true;
    const int type = object->GetObjectType();
    if (type == OBJECT_TYPE_MAPOBJECT) return !static_cast<const CMatrixMapObject *>(object)->m_WarFogRuinHidden;
    if (type != OBJECT_TYPE_ROBOTAI && type != OBJECT_TYPE_BUILDING && type != OBJECT_TYPE_CANNON &&
        type != OBJECT_TYPE_FLYER) return true;
    if (object->GetSide() == PlayerSideId() || AreBattleAllies(object->GetSide(), PlayerSideId())) return true;
    const auto &position = object->GetGeoCenter();
    return WarFogAt(position.x, position.y) == 2;
}

BYTE CMatrixMap::WarFogOpacity(float worldX, float worldY) const
{
    if (m_ObserverMode || m_WarFog.empty()) return 0;
    constexpr float cellSize = GLOBAL_SCALE * WarFogCell;
    const float x = max(0.f, min(float(m_WarFogWidth - 1), worldX / cellSize - .5f));
    const float y = max(0.f, min(float(m_WarFogHeight - 1), worldY / cellSize - .5f));
    const int left = int(x), bottom = int(y);
    const int right = min(left + 1, m_WarFogWidth - 1), top = min(bottom + 1, m_WarFogHeight - 1);
    const float u = x - left, v = y - bottom;
    const auto alpha = [this](int col, int row) {
        constexpr float states[] = {208.f, 112.f, 0.f};
        return states[m_WarFog[row * m_WarFogWidth + col]];
    };
    const float a = alpha(left, bottom) * (1.f - u) + alpha(right, bottom) * u;
    const float b = alpha(left, top) * (1.f - u) + alpha(right, top) * u;
    return BYTE(a * (1.f - v) + b * v + .5f);
}

void CMatrixMap::UpdateWarFog()
{
    if (m_WarFog.empty() || GetTime() - m_WarFogLastUpdate < 100) return;
    const bool initial = m_WarFogLastUpdate == -1000;
    m_WarFogLastUpdate = GetTime();
    for (int cell : m_WarFogVisible) m_WarFog[cell] = 1;
    m_WarFogVisible.clear();
    const float cellSize = GLOBAL_SCALE * WarFogCell;
    const float radius = float(m_WarFogRadius) / WarFogCell;

    auto reveal = [this, cellSize, radius](CMatrixMapStatic *object) {
        if (!object->IsLiveRobot() && !object->IsLiveBuilding() && !object->IsLiveCannon() &&
            (!object->IsFlyer() || object->IsDIP())) return;
        if (object->GetSide() != PlayerSideId() && !AreBattleAllies(object->GetSide(), PlayerSideId())) return;
        const auto &position = object->GetGeoCenter();
        const float cx = position.x / cellSize, cy = position.y / cellSize;
        const int right = min(m_WarFogWidth - 1, int(floorf(cx + radius)));
        const int top = min(m_WarFogHeight - 1, int(floorf(cy + radius)));
        for (int y = max(0, int(floorf(cy - radius))); y <= top; ++y)
            for (int x = max(0, int(floorf(cx - radius))); x <= right; ++x)
            {
                if ((x != int(cx) || y != int(cy)) && POW2(x + .5f - cx) + POW2(y + .5f - cy) > radius * radius) continue;
                const int index = y * m_WarFogWidth + x;
                if (m_WarFog[index] == 2) continue;
                m_WarFog[index] = 2;
                m_WarFogVisible.push_back(index);
            }
    };
    for (auto *object = CMatrixMapStatic::GetFirstLogic(); object; object = object->GetNextLogic()) reveal(object);
    for (auto *flyer : m_ProducedFlyers) reveal(flyer);
    UpdateWarFogMemory(initial);
}

void CMatrixMap::ClearWarFogMemory()
{
    for (const auto &entry : m_WarFogStructures) entry.first->Release();
    m_WarFogStructures.clear();
    for (const auto &entry : m_WarFogRuins) entry.first->Release();
    m_WarFogRuins.clear();
}

void CMatrixMap::RememberWarFogRuin(CMatrixMapObject *ruin, const D3DXVECTOR3 &site)
{
    if (WarFogAt(site.x, site.y) == 2) return;
    ruin->m_WarFogRuinHidden = true;
    m_WarFogRuins.emplace_back(ruin->GetCore(DEBUG_CALL_INFO), site);
}

void CMatrixMap::UpdateWarFogMemory(bool initial)
{
    for (auto *object = CMatrixMapStatic::GetFirstLogic(); object; object = object->GetNextLogic())
    {
        const bool cannon = object->IsLiveCannon();
        if (!cannon && !object->IsLiveBuilding()) continue;
        if (!initial && !PlayerFactionCanSee(object)) continue;
        object->RNeed(MR_Matrix | MR_Graph);

        auto *core = object->GetCore(DEBUG_CALL_INFO);
        auto it = m_WarFogStructures.find(core);
        if (it == m_WarFogStructures.end()) it = m_WarFogStructures.emplace(core, WarFogStructure{}).first;
        else core->Release();
        auto &memory = it->second;
        memory.center = object->GetGeoCenter();
        memory.radius = object->GetRadius();
        memory.side = object->GetSide();
        memory.cannon = cannon;
        memory.base = object->IsBase();
        memory.terrainColor = object->GetTerrainColor();
        memory.models.clear();
        const auto save = [&memory](CVectorObjectAnim *model, const D3DXMATRIX &matrix) {
            if (model && model->VO())
                memory.models.push_back({model->VO(), model->GetSkin(), matrix, model->GetVOFrame()});
        };
        if (cannon)
        {
            auto *turret = object->AsCannon();
            for (int i = 0; i < turret->m_UnitCnt; ++i)
                save(turret->m_Unit[i].m_Graph, turret->m_Unit[i].m_Matrix);
        }
        else if (auto *group = object->AsBuilding()->m_GGraph)
        {
            group->RNeed(VOUF_MATRIX);
            for (auto *unit = group->m_First; unit; unit = unit->m_Next)
                save(unit->m_Obj, unit->m_MatrixWorld);
        }
    }

    for (auto it = m_WarFogStructures.begin(); it != m_WarFogStructures.end(); )
    {
        const auto &site = it->second.center;
        const auto *object = it->first->m_Object;
        // Surveying the remembered location confirms either an empty site or its current occupant.
        if (WarFogAt(site.x, site.y) == 2 &&
            (!object || (!object->IsLiveCannon() && !object->IsLiveBuilding()) || !PlayerFactionCanSee(object)))
        {
            it->first->Release();
            it = m_WarFogStructures.erase(it);
        }
        else ++it;
    }

    for (auto it = m_WarFogRuins.begin(); it != m_WarFogRuins.end(); )
    {
        auto *ruin = static_cast<CMatrixMapObject *>(it->first->m_Object);
        if (!ruin || WarFogAt(it->second.x, it->second.y) == 2)
        {
            if (ruin) ruin->m_WarFogRuinHidden = false;
            it->first->Release();
            it = m_WarFogRuins.erase(it);
        }
        else ++it;
    }
}

void CMatrixMap::PrepareWarFogStructures()
{
    if (m_ObserverMode) return;
    for (const auto &entry : m_WarFogStructures)
    {
        const auto &memory = entry.second;
        if (WarFogAt(memory.center.x, memory.center.y) == 2 ||
            !m_Camera.IsInFrustum(memory.center, memory.radius)) continue;
        for (const auto &model : memory.models) model.geometry->BeforeDraw();
    }
}

void CMatrixMap::DrawWarFogStructures()
{
    if (m_ObserverMode) return;
    for (const auto &entry : m_WarFogStructures)
    {
        const auto &memory = entry.second;
        if (WarFogAt(memory.center.x, memory.center.y) == 2 ||
            !m_Camera.IsInFrustum(memory.center, memory.radius)) continue;
        if (g_RenderModelProfile) SetRenderModelProfileObjectType(memory.cannon ? OBJECT_TYPE_CANNON : OBJECT_TYPE_BUILDING);
        g_Sampler.SetModelMipBias(memory.cannon ? m_BiasCannons : m_BiasBuildings);
        const DWORD sideTexture = (DWORD)GetSideColorTexture(memory.side)->Tex();
        const DWORD tint = 0xFF000000 | ((memory.terrainColor & 0x00FEFEFE) >> 1);
        for (const auto &model : memory.models)
        {
            g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR, tint);
            g_D3DD->SetTransform(D3DTS_WORLD, &model.matrix);
            model.geometry->Draw(model.frame, sideTexture, model.skin);
        }
    }
}

void CMatrixMap::DrawWarFog()
{
    if (m_ObserverMode) return;
    if (m_WarFog.empty()) return;
    const ScopedRenderState state(L"world fog");
    if (!state) return;
    HRESULT result = SetDiffuseOverlayState(D3DFVF_XYZ | D3DFVF_DIFFUSE, true);
    if (SUCCEEDED(result)) result = g_D3DD->SetTransform(D3DTS_WORLD, &GetIdentityMatrix());
    if (SUCCEEDED(result)) result = g_D3DD->SetTransform(D3DTS_VIEW, &m_Camera.GetViewMatrix());
    if (SUCCEEDED(result)) result = g_D3DD->SetTransform(D3DTS_PROJECTION, &m_Camera.GetProjMatrix());
    if (FAILED(result))
    {
        ReportRenderFailure(L"prepare world fog", result);
        return;
    }

    struct Vertex { float x, y, z; DWORD color; };
    std::vector<Vertex> vertices;
    vertices.reserve(MAP_GROUP_SIZE * MAP_GROUP_SIZE * 6);
    for (int group = 0; group < m_VisibleGroupsCount; ++group)
    {
        auto *region = m_VisibleGroups[group];
        if (!region) continue;
        const auto &first = region->GetPos0(), &last = region->GetPos1();
        const int x0 = max(0, int(first.x / GLOBAL_SCALE)), y0 = max(0, int(first.y / GLOBAL_SCALE));
        const int x1 = min(m_Size.x, int(last.x / GLOBAL_SCALE)), y1 = min(m_Size.y, int(last.y / GLOBAL_SCALE));
        vertices.clear();
        for (int y = y0; y < y1; ++y)
            for (int x = x0; x < x1; ++x)
            {
                auto point = [this](int col, int row) {
                    const float wx = col * GLOBAL_SCALE, wy = row * GLOBAL_SCALE;
                    return Vertex{ wx, wy, max(0.f, PointGet(col, row)->z) + .4f,
                        DWORD(WarFogOpacity(wx, wy)) << 24 };
                };
                const Vertex a = point(x, y), b = point(x + 1, y), c = point(x, y + 1), d = point(x + 1, y + 1);
                if (!(a.color | b.color | c.color | d.color)) continue;
                vertices.insert(vertices.end(), { a, b, d, a, d, c });
            }
        if (vertices.empty()) continue;
        result = DrawDiffuseOverlayTriangles(vertices.data(), UINT(vertices.size() / 3), sizeof(Vertex));
        if (FAILED(result))
        {
            ReportRenderFailure(L"draw world fog", result);
            return;
        }
    }
}

void CMatrixMap::DrawSky(void)
{
    DTRACE();

    ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MAGFILTER,			D3DTEXF_LINEAR));
	ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MINFILTER,			D3DTEXF_LINEAR));
	ASSERT_DX(g_Sampler.SetState(0,D3DSAMP_MIPFILTER,			D3DTEXF_NONE));

    g_D3DD->SetRenderState(D3DRS_FOGENABLE, FALSE);
    g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE, FALSE);
    g_D3DD->SetRenderState(D3DRS_ALPHATESTENABLE, FALSE);

    if (g_Config.m_SkyBox != 0 && m_SkyTex[0].tex)
    {

        ASSERT_DX(g_D3DD->SetSamplerState(0, D3DSAMP_ADDRESSU,  D3DTADDRESS_CLAMP));
        ASSERT_DX(g_D3DD->SetSamplerState(0, D3DSAMP_ADDRESSV,  D3DTADDRESS_CLAMP));

        if (m_SkyboxTint == 0xFFFFFFFF) SetColorOpSelect(0, D3DTA_TEXTURE);
        else
        {
            g_D3DD->SetRenderState(D3DRS_LIGHTING, FALSE);
            SetColorOpAnyOrder(0, D3DTOP_MODULATE, D3DTA_TEXTURE, D3DTA_DIFFUSE);
        }
        SetColorOpDisable(1);
        SetAlphaOpDisable(0);

        g_D3DD->SetRenderState( D3DRS_ZENABLE,     FALSE );
        g_D3DD->SetRenderState( D3DRS_ZWRITEENABLE,     FALSE );
        g_D3DD->SetRenderState( D3DRS_CULLMODE,   D3DCULL_CW );

        D3DXMATRIX wo;
        D3DXMatrixPerspectiveFovLH(&wo,CAM_HFOV,float(g_ScreenX)* m_Camera.GetResYInversed(), 0.01f, 3);
        ASSERT_DX(g_D3DD->SetTransform( D3DTS_PROJECTION, &wo ));

        ASSERT_DX(g_D3DD->SetTransform( D3DTS_WORLD, &GetIdentityMatrix() ));

        m_Camera.CalcSkyMatrix(wo);
        ASSERT_DX(g_D3DD->SetTransform( D3DTS_VIEW, &wo));
        //ASSERT_DX(g_D3DD->SetTransform( D3DTS_VIEW, &GetIdentityMatrix() ));

        SVert_V3_C_UV verts[4];
        for (auto &vertex : verts) vertex.color = m_SkyboxTint;


        float cut_dn = (200 + m_Camera.GetFrustumCenter().z) * 0.5f * INVERT(MAX_VIEW_DISTANCE) + 0.5f;
        float cut_up = 0.0f;

        float geo_dn = 2 * (1.0f - cut_dn) - 1;

        CInstDraw::BeginDraw(IDFVF_V3_C_UV);

        int tex = SKY_FORE;
        float v1 = (m_SkyTex[tex].v1-m_SkyTex[tex].v0) * cut_dn + m_SkyTex[tex].v0;
        verts[0].p = D3DXVECTOR3(-1,1,1);       verts[0].tu = m_SkyTex[tex].u0; verts[0].tv = m_SkyTex[tex].v0;
        verts[1].p = D3DXVECTOR3(-1,geo_dn,1);  verts[1].tu = m_SkyTex[tex].u0; verts[1].tv = v1;
        verts[2].p = D3DXVECTOR3(1,1,1);        verts[2].tu = m_SkyTex[tex].u1; verts[2].tv = m_SkyTex[tex].v0;
        verts[3].p = D3DXVECTOR3(1,geo_dn,1);   verts[3].tu = m_SkyTex[tex].u1; verts[3].tv = v1;
        
        CInstDraw::AddVerts(verts, m_SkyTex[tex].tex);

        tex = SKY_RITE;
        v1 = (m_SkyTex[tex].v1-m_SkyTex[tex].v0) * cut_dn + m_SkyTex[tex].v0;
        verts[0].p = D3DXVECTOR3(1,1,1);        verts[0].tu = m_SkyTex[tex].u0; verts[0].tv = m_SkyTex[tex].v0;
        verts[1].p = D3DXVECTOR3(1,geo_dn,1);   verts[1].tu = m_SkyTex[tex].u0; verts[1].tv = v1;
        verts[2].p = D3DXVECTOR3(1,1,-1);       verts[2].tu = m_SkyTex[tex].u1; verts[2].tv = m_SkyTex[tex].v0;
        verts[3].p = D3DXVECTOR3(1,geo_dn,-1);  verts[3].tu = m_SkyTex[tex].u1; verts[3].tv = v1;

        CInstDraw::AddVerts(verts, m_SkyTex[tex].tex);

        tex = SKY_LEFT;
        v1 = (m_SkyTex[tex].v1-m_SkyTex[tex].v0) * cut_dn + m_SkyTex[tex].v0;
        verts[0].p = D3DXVECTOR3(-1,1,-1);      verts[0].tu = m_SkyTex[tex].u0; verts[0].tv = m_SkyTex[tex].v0;
        verts[1].p = D3DXVECTOR3(-1,geo_dn,-1); verts[1].tu = m_SkyTex[tex].u0; verts[1].tv = v1;
        verts[2].p = D3DXVECTOR3(-1,1,1);       verts[2].tu = m_SkyTex[tex].u1; verts[2].tv = m_SkyTex[tex].v0;
        verts[3].p = D3DXVECTOR3(-1,geo_dn,1);  verts[3].tu = m_SkyTex[tex].u1; verts[3].tv = v1;

        CInstDraw::AddVerts(verts, m_SkyTex[tex].tex);
        
        tex = SKY_BACK;
        v1 = (m_SkyTex[tex].v1-m_SkyTex[tex].v0) * cut_dn + m_SkyTex[tex].v0;
        verts[0].p = D3DXVECTOR3(1,1,-1);       verts[0].tu = m_SkyTex[tex].u0; verts[0].tv = m_SkyTex[tex].v0;
        verts[1].p = D3DXVECTOR3(1,geo_dn,-1);  verts[1].tu = m_SkyTex[tex].u0; verts[1].tv = v1;
        verts[2].p = D3DXVECTOR3(-1,1,-1);      verts[2].tu = m_SkyTex[tex].u1; verts[2].tv = m_SkyTex[tex].v0;
        verts[3].p = D3DXVECTOR3(-1,geo_dn,-1); verts[3].tu = m_SkyTex[tex].u1; verts[3].tv = v1;

        CInstDraw::AddVerts(verts, m_SkyTex[tex].tex);

        CInstDraw::ActualDraw();

        g_D3DD->SetRenderState( D3DRS_CULLMODE,   D3DCULL_CCW );


        float SH1 = float(g_ScreenY * 0.270416666666667);
        float SH2 = float(g_ScreenY * 0.07);

        g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE, TRUE);

        DWORD m_SkyColorUp = m_SkyColor & 0x00FFFFFF;
        SVert_V4_C v[6];
        v[0].p = D3DXVECTOR4(0, m_SkyHeight-SH1, 0.0f, 1.0f); v[0].col = m_SkyColorUp;
        v[1].p = D3DXVECTOR4(float(g_ScreenX), m_SkyHeight-SH1, 0.0f, 1.0f); v[1].col = m_SkyColorUp;
        v[2].p = D3DXVECTOR4(0, m_SkyHeight-SH2, 0.0f, 1.0f); v[2].col = m_SkyColor;
        v[3].p = D3DXVECTOR4(float(g_ScreenX), m_SkyHeight-SH2, 0.0f, 1.0f); v[3].col = m_SkyColor;
        v[4].p = D3DXVECTOR4(0, m_SkyHeight, 0.0f, 1.0f); v[4].col = m_SkyColor;
        v[5].p = D3DXVECTOR4(float(g_ScreenX), m_SkyHeight, 0.0f, 1.0f); v[5].col = m_SkyColor;

        SetAlphaOpSelect(0, D3DTA_DIFFUSE);
        
        SetColorOpSelect(0, D3DTA_DIFFUSE);
        SetColorOpDisable(1);
            
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,	FALSE));
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,	FALSE));

        CInstDraw::BeginDraw(IDFVF_V4_C);
        CInstDraw::AddVerts(v, NULL);
        CInstDraw::AddVerts(v+2, NULL);
        CInstDraw::ActualDraw();


    } else
    {
        // do not draw skybox

        float SH1 = float(g_ScreenY * 0.270416666666667);
        float SH2 = float(g_ScreenY * 0.07);

        DWORD m_SkyColorUp = 0x00000000;
        SVert_V4_C v[6];
        v[0].p = D3DXVECTOR4(0, m_SkyHeight-SH1, 0.0f, 1.0f); v[0].col = m_SkyColorUp;
        v[1].p = D3DXVECTOR4(float(g_ScreenX), m_SkyHeight-SH1, 0.0f, 1.0f); v[1].col = m_SkyColorUp;

        v[2].p = D3DXVECTOR4(0, m_SkyHeight-SH2, 0.0f, 1.0f); v[2].col = m_SkyColor;
        v[3].p = D3DXVECTOR4(float(g_ScreenX), m_SkyHeight-SH2, 0.0f, 1.0f); v[3].col = m_SkyColor;

        v[4].p = D3DXVECTOR4(0, m_SkyHeight, 0.0f, 1.0f); v[4].col = m_SkyColor;
        v[5].p = D3DXVECTOR4(float(g_ScreenX), m_SkyHeight, 0.0f, 1.0f); v[5].col = m_SkyColor;

        if (v[0].p.y > 0)
        {
            v[0].p.y = 0;
            v[1].p.y = 0;
        }


        SetAlphaOpDisable(0);
        
        SetColorOpSelect(0, D3DTA_DIFFUSE);
        SetColorOpDisable(1);
            

        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,	FALSE));
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,	FALSE));

        CInstDraw::BeginDraw(IDFVF_V4_C);
        CInstDraw::AddVerts(v, NULL);
        CInstDraw::AddVerts(v+2, NULL);
        CInstDraw::ActualDraw();


        //D3DRECT r;
        //r.x1 = 0;
        //r.y1 = Float2Int(g_MatrixMap->m_SkyHeight);
        //r.x2 = g_ScreenX;
        //r.y2 = r.y1 + 20;
        //ASSERT_DX(g_D3DD->Clear( 1, &r, D3DCLEAR_TARGET, g_MatrixMap->m_SkyColor, 1.0f, 0 ));
    }

    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,	TRUE));
    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,	TRUE));
    g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE, FALSE);

}

void CMatrixMap::DrawNavigationGrid()
{
    CPoint formationAnchor;
    D3DXVECTOR2 formationDirection;
    const bool preview = m_PlayerSide && m_PlayerSide->FormationPreview(formationAnchor, formationDirection);
    if ((!m_DebugNavigationGrid && !m_DebugCollisionShapes && !preview) || !m_Move)
        return;

    const ScopedRenderState state(L"navigation overlay");
    if (!state) return;
    HRESULT result = SetDiffuseOverlayState(D3DFVF_XYZ | D3DFVF_DIFFUSE, true);
    if (SUCCEEDED(result)) result = g_D3DD->SetTransform(D3DTS_WORLD, &GetIdentityMatrix());
    if (FAILED(result))
    {
        ReportRenderFailure(L"prepare navigation overlay", result);
        return;
    }

    struct Vertex { float x, y, z; DWORD color; };
    Vertex vertices[1024];
    unsigned count = 0;
    auto flush = [&]() {
        if (!count) return;
        if (SUCCEEDED(result))
            result = RenderDrawDevice()->DrawPrimitiveUP(D3DPT_LINELIST, count / 2, vertices, sizeof(Vertex));
        count = 0;
    };
    auto line = [&](Vertex a, Vertex b) {
        if (count == 1024) flush();
        vertices[count++] = a;
        vertices[count++] = b;
    };

    // Bound the diagnostic workload even if the player zooms out on a large map.
    constexpr int radius = 72;
    const auto &center = m_Camera.GetFrustumCenter();
    const int cx = TruncFloat(center.x / GLOBAL_SCALE_MOVE);
    const int cy = TruncFloat(center.y / GLOBAL_SCALE_MOVE);
    const int left = max(0, cx - radius);
    const int top = max(0, cy - radius);
    const int right = min(m_SizeMove.x, cx + radius);
    const int bottom = min(m_SizeMove.y, cy + radius);
    if (m_DebugNavigationGrid || m_DebugCollisionShapes)
    for (int y = top; y < bottom; ++y)
        for (int x = left; x < right; ++x)
        {
            constexpr DWORD chassisMask = 31;
            const DWORD blocked = MoveGet(x, y)->m_Stop & chassisMask;
            if (!m_DebugNavigationGrid && !blocked) continue;
            const DWORD color = blocked == 0 ? 0x8044ee88 :
                blocked == chassisMask ? 0xd4ff5050 : 0xa4ffcc55;
            const float x0 = x * GLOBAL_SCALE_MOVE;
            const float y0 = y * GLOBAL_SCALE_MOVE;
            const float x1 = (x + 1) * GLOBAL_SCALE_MOVE;
            const float y1 = (y + 1) * GLOBAL_SCALE_MOVE;
            auto point = [&](float wx, float wy, DWORD tint) {
                return Vertex{wx, wy, max(WATER_LEVEL, GetZ(wx, wy)) + 0.3f, tint};
            };
            const Vertex a = point(x0, y0, color), b = point(x1, y0, color);
            const Vertex c = point(x1, y1, color), d = point(x0, y1, color);
            line(a, b);
            line(b, c);
            line(c, d);
            line(d, a);

        }
    flush();
    // Draw the lower layer and targets through the bridge for debugging.
    g_D3DD->SetRenderState(D3DRS_ZENABLE, FALSE);

    if (m_DebugNavigationGrid && m_BridgeUnderpasses.Active()) {
        constexpr int footprint=ROBOT_MOVECELLS_PER_SIZE, half=footprint/2;
        for (int y=top;y<bottom;++y) for (int x=left;x<right;++x) {
            if (!m_BridgeUnderpasses.HasCell(x,y)) continue;
            int allowed=0;
            for (int chassis=0;chassis<5;++chassis)
                allowed+=CanOccupyMoveCell(chassis,footprint,x-half,y-half,true);
            const DWORD color=allowed==5 ? 0xd450eaff : allowed ? 0xd4b782ff : 0xc8f459a1;
            const float x0=x*GLOBAL_SCALE_MOVE+1.5f, y0=y*GLOBAL_SCALE_MOVE+1.5f;
            const float x1=(x+1)*GLOBAL_SCALE_MOVE-1.5f, y1=(y+1)*GLOBAL_SCALE_MOVE-1.5f;
            auto floorPoint=[&](float wx,float wy) {
                return Vertex{wx,wy,max(WATER_LEVEL,m_BridgeUnderpasses.Ground(wx,wy))+0.45f,color};
            };
            const auto a=floorPoint(x0,y0),b=floorPoint(x1,y0);
            const auto c=floorPoint(x1,y1),d=floorPoint(x0,y1);
            line(a,b);
            line(b,c);
            line(c,d);
            line(d,a);
            if (!allowed) { line(a,c); line(b,d); }
        }
        flush();
    }

    auto asVertex = [](const D3DXVECTOR3 &point, DWORD color) {
        return Vertex{point.x, point.y, point.z, color};
    };
    auto stroke = [&](const D3DXVECTOR3 &a, const D3DXVECTOR3 &b, DWORD color) {
        line(asVertex(a, color), asVertex(b, color));
    };
    auto marker = [&](const D3DXVECTOR3 &point, float size, DWORD color) {
        const D3DXVECTOR3 a(point.x - size, point.y, point.z), b(point.x, point.y - size, point.z);
        const D3DXVECTOR3 c(point.x + size, point.y, point.z), d(point.x, point.y + size, point.z);
        stroke(a, b, color);
        stroke(b, c, color);
        stroke(c, d, color);
        stroke(d, a, color);
        stroke(point, point + D3DXVECTOR3(0, 0, size * 2), color);
    };

    if (preview)
    {
        constexpr int half = ROBOT_MOVECELLS_PER_SIZE / 2;
        const float x = (formationAnchor.x + half)*GLOBAL_SCALE_MOVE;
        const float y = (formationAnchor.y + half)*GLOBAL_SCALE_MOVE;
        const D3DXVECTOR3 origin(x,y,GetZ(x,y)+4.0f);
        const D3DXVECTOR3 direction(formationDirection.x,formationDirection.y,0);
        const D3DXVECTOR3 lateral(-direction.y,direction.x,0);
        const D3DXVECTOR3 tip = origin + direction*70.0f;
        constexpr DWORD color = 0xffff6bcd;
        stroke(origin-lateral*25.0f,origin+lateral*25.0f,color);
        stroke(origin,tip,color);
        stroke(tip,tip-direction*18.0f+lateral*11.0f,color);
        stroke(tip,tip-direction*18.0f-lateral*11.0f,color);
    }

    if (m_DebugNavigationGrid)
    {
        constexpr DWORD route = 0xff54aaff, lowerRoute = 0xff51fff0;
        constexpr DWORD waypoint = 0xffffb340, goal = 0xffff54cc;
        constexpr int half = ROBOT_MOVECELLS_PER_SIZE / 2;
        auto routePoint = [&](int x, int y, bool lower) {
            const float wx = (x + half) * GLOBAL_SCALE_MOVE, wy = (y + half) * GLOBAL_SCALE_MOVE;
            return D3DXVECTOR3(wx, wy, GetRobotSurfaceZ(wx, wy, lower) + 2.5f);
        };

        for (auto *object = CMatrixMapStatic::GetFirstLogic(); object; object = object->GetNextLogic())
        {
            if (!object->IsLiveRobot()) continue;
            auto *robot = object->AsRobot();
            const D3DXVECTOR3 &position = robot->GetGeoCenter();
            const bool selected = robot->IsSelected() || (m_PlayerSide && m_PlayerSide->GetArcadedObject() == object);
            if (!selected && (fabsf(position.x - center.x) > radius * GLOBAL_SCALE_MOVE ||
                              fabsf(position.y - center.y) > radius * GLOBAL_SCALE_MOVE)) continue;
            if (!robot->FindOrderLikeThat(ROT_MOVE_TO) && !robot->FindOrderLikeThat(ROT_MOVE_TO_BACK) &&
                !robot->FindOrderLikeThat(ROT_MOVE_RETURN)) continue;
            if (!MoveGetTest(robot->m_DesX, robot->m_DesY)) continue;

            const bool bridge = robot->m_BridgeDestX>=0 && robot->m_BridgeNext<robot->m_BridgePath.size();
            D3DXVECTOR3 previous(robot->m_PosX, robot->m_PosY,
                GetRobotSurfaceZ(robot->m_PosX, robot->m_PosY, robot->m_BridgeLower) + 2.5f);
            bool hasNext = false;
            if (bridge)
            {
                for (size_t i = robot->m_BridgeNext; i < robot->m_BridgePath.size(); ++i)
                {
                    const auto &step = robot->m_BridgePath[i];
                    D3DXVECTOR3 next = routePoint(step.x, step.y, step.lower);
                    stroke(previous, next, step.lower ? lowerRoute : route);
                    if (!hasNext) marker(next, 6.0f, waypoint);
                    previous = next;
                    hasNext = true;
                }
            }
            else
            {
                const int end = min(robot->m_MovePathCnt, MatrixPathMoveMax);
                for (int i = max(0, robot->m_MovePathCur + 1); i < end; ++i)
                {
                    const CPoint &step = robot->m_MovePath[i];
                    D3DXVECTOR3 next = routePoint(step.x, step.y, false);
                    stroke(previous, next, route);
                    if (!hasNext) marker(next, 6.0f, waypoint);
                    else if (selected) marker(next, 2.0f, route);
                    previous = next;
                    hasNext = true;
                }
            }

            const bool pathEndsAtTarget = bridge && robot->m_BridgeDestX==robot->m_DesX &&
                robot->m_BridgeDestY==robot->m_DesY;
            const bool targetLower = pathEndsAtTarget ? robot->m_BridgePath.back().lower
                : robot->MatchesMoveSurface(EBridgeGoalSurface::Lower,true);
            const auto target = routePoint(robot->m_DesX, robot->m_DesY,targetLower);
            marker(target, selected ? 12.0f : 8.0f, goal);
            if (!hasNext)
            {
                // The order already has an assigned target while its route is pending.
                stroke(target - D3DXVECTOR3(3, 3, 0), target + D3DXVECTOR3(3, 3, 0), goal);
                stroke(target - D3DXVECTOR3(3, -3, 0), target + D3DXVECTOR3(3, -3, 0), goal);
            }
        }
    }

    if (m_DebugCollisionShapes)
    {
        static const auto unitCircle = [] {
            std::array<D3DXVECTOR2, 24> points;
            for (size_t i = 0; i < points.size(); ++i)
            {
                float angle = float(i) * (2.0f * D3DX_PI / points.size());
                points[i] = D3DXVECTOR2(cosf(angle), sinf(angle));
            }
            return points;
        }();
        auto circle = [&](const D3DXVECTOR3 &origin, float radius, int plane, DWORD color) {
            auto point = [&](const D3DXVECTOR2 &p) {
                if (plane == 0) return origin + D3DXVECTOR3(p.x * radius, p.y * radius, 0);
                if (plane == 1) return origin + D3DXVECTOR3(p.x * radius, 0, p.y * radius);
                return origin + D3DXVECTOR3(0, p.x * radius, p.y * radius);
            };
            for (size_t i = 0; i < unitCircle.size(); ++i)
                stroke(point(unitCircle[i]), point(unitCircle[(i + 1) % unitCircle.size()]), color);
        };
        std::vector<CMatrixMapStatic *> nearby;
        const float distance = radius * GLOBAL_SCALE_MOVE * 1.42f;
        FindObjects(D3DXVECTOR2(center.x, center.y), distance, 1.0f, TRACE_ALL, nullptr,
            [](const D3DXVECTOR2 &, CMatrixMapStatic *object, DWORD user) {
                reinterpret_cast<std::vector<CMatrixMapStatic *> *>(user)->push_back(object);
                return true;
            }, reinterpret_cast<DWORD>(&nearby));

        for (auto *object : nearby)
        {
            const auto &position = object->GetGeoCenter();
            const float radius = object->GetRadius();
            if (radius > 0.0f && std::isfinite(radius))
                for (int plane = 0; plane < 3; ++plane)
                    circle(position, radius, plane, 0xbbb077ff);

            if (object->IsLiveRobot())
            {
                auto *robot = object->AsRobot();
                const float z = GetRobotSurfaceZ(robot->m_PosX, robot->m_PosY, robot->m_BridgeLower);
                const MatrixRobotCollision::Prism hull(robot->m_Forward.x,robot->m_Forward.y,COLLIDE_BOT_R);
                const D3DXVECTOR3 top(0,0,MatrixRobotCollision::Height);
                const auto point=[&](size_t i) {
                    const auto &p=hull.points[i];
                    return D3DXVECTOR3(robot->m_PosX+p.x,robot->m_PosY+p.y,z+1.5f);
                };
                constexpr DWORD color=0xffffa436;
                for (size_t i=0; i<hull.points.size(); ++i) {
                    const auto a=point(i), b=point((i+1)%hull.points.size());
                    stroke(a,b,color);
                    stroke(a+top,b+top,color);
                    stroke(a,a+top,color);
                }
            }
            else if (object->IsLiveCannon())
            {
                const auto &p = object->AsCannon()->m_Pos;
                circle(D3DXVECTOR3(p.x, p.y, GetZ(p.x, p.y) + 1.5f), CANNON_COLLIDE_R, 0, 0xffffe55a);
            }
        }
    }
    flush();
    if (FAILED(result)) ReportRenderFailure(L"draw navigation overlay", result);
}

void CMatrixMap::Draw(void)
{
    DTRACE();

    float fBias = -1.0f;

    if (FLAG(g_MatrixMap->m_Flags, MMFLAG_SKY_ON))
    {
        DrawSky();
    }

    ASSERT_DX(g_D3DD->SetSamplerState(0, D3DSAMP_ADDRESSU,  D3DTADDRESS_WRAP));
    ASSERT_DX(g_D3DD->SetSamplerState(0, D3DSAMP_ADDRESSV,  D3DTADDRESS_WRAP));

    // enable fogging

    const bool customFog = m_MapFogEnd > 0.f;
    if (customFog || (!EditorCapturePending() && FLAG(m_Flags, MMFLAG_FOG_ON)))
    {

        float Start   = customFog ? m_MapFogStart : float(MAX_VIEW_DISTANCE * FOG_NEAR_K);
        float End     = customFog ? m_MapFogEnd : float(MAX_VIEW_DISTANCE * FOG_FAR_K);
        if( g_D3DDCaps.RasterCaps & D3DPRASTERCAPS_WFOG )
        {
        } else
        {
            Start /= MAX_VIEW_DISTANCE;
            End /= MAX_VIEW_DISTANCE;
        }
        // Enable fog blending.
        g_D3DD->SetRenderState(D3DRS_FOGENABLE, TRUE);
     
        // Set the fog color.
        g_D3DD->SetRenderState(D3DRS_FOGCOLOR, customFog ? m_MapFogColor : m_SkyColor);
        
        g_D3DD->SetRenderState(D3DRS_FOGVERTEXMODE,  D3DFOG_NONE );
        g_D3DD->SetRenderState(D3DRS_FOGTABLEMODE, D3DFOG_LINEAR);
        g_D3DD->SetRenderState(D3DRS_FOGSTART, *(DWORD *)(&Start));
        g_D3DD->SetRenderState(D3DRS_FOGEND,   *(DWORD *)(&End));

    } else
    {
        g_D3DD->SetRenderState(D3DRS_FOGENABLE, FALSE);

    }


    // one per frame
    ASSERT_DX(g_D3DD->SetTransform( D3DTS_VIEW, &m_Camera.GetViewMatrix()));
    ASSERT_DX(g_D3DD->SetTransform( D3DTS_PROJECTION,&m_Camera.GetProjMatrix()));

    //DrawObjects();
    //DrawLandscape();



    RESETFLAG(m_Flags, MMFLAG_OBJECTS_DRAWN);
    if (RenderProfileActive()) SetRenderProfileVisibility(m_VisibleGroupsCount, CMatrixMapStatic::GetVisObjCnt());
    CaptureRenderPass(RenderCapturePass::Background);
    const auto drawObjects = [this] {
        TraceRenderState(FLAG(m_Flags, MMFLAG_OBJECTS_DRAWN) ? "objects.selection" : "objects", m_Camera);
        MeasureRenderPhase(RenderPhase::Objects, [this] { DrawObjects(); });
        CaptureRenderPass(FLAG(m_Flags, MMFLAG_OBJECTS_DRAWN) ? RenderCapturePass::Selection : RenderCapturePass::Objects);
    };
    const auto drawTerrain = [this] {
        TraceRenderState("terrain", m_Camera);
        MeasureRenderPhase(RenderPhase::Terrain, [this] { DrawSceneLandscape(); });
        CaptureRenderPass(RenderCapturePass::Terrain);
    };
    if (FLAG(g_Flags, GFLAG_STENCILAVAILABLE) && g_Config.m_IzvratMS)
    {
        bool domask = CMultiSelection::DrawAllPass1Begin();
        drawObjects();
        drawTerrain();
        if (domask)
        {
            CMultiSelection::DrawAllPass2Begin();
            SETFLAG(m_Flags, MMFLAG_OBJECTS_DRAWN);
            drawObjects();

            //g_D3DD->SetRenderState(D3DRS_FILLMODE, D3DFILL_SOLID);
            //CMatrixMapGroup::BeforeDrawAll();
            //DrawLandscape();
            CMultiSelection::DrawAllPassEnd();
        }
    } else
    {
        drawObjects();
        drawTerrain();
    }

    for(int i=0;i<4;i++)  {  ASSERT_DX(g_D3DD->SetSamplerState(i,D3DSAMP_MIPMAPLODBIAS,		*((LPDWORD) (&(fBias)))));   }

    TraceRenderState("decals", m_Camera);
    if (g_Config.m_TextureQuality)
    {
        g_Sampler.SetMipBias(0, g_Sampler.SmoothMipBias(fBias, m_Camera.FarMipBlend()));
        g_Sampler.SetState(0, D3DSAMP_MINFILTER, D3DTEXF_LINEAR);
        g_Sampler.SetState(0, D3DSAMP_MIPFILTER, D3DTEXF_LINEAR);
    }
    CMatrixEffectLandscapeSpot::DrawAll(); // we should draw landscape spots immediately after draw landscape

    CaptureRenderPass(RenderCapturePass::Decals);
    TraceRenderState("water", m_Camera);
    MeasureRenderPhase(RenderPhase::Water, [this] { DrawWater(); });
    CaptureRenderPass(RenderCapturePass::Water);

    fBias = 0.0f;
    for(int i=0;i<4;i++)  {  ASSERT_DX(g_D3DD->SetSamplerState(i,D3DSAMP_MIPMAPLODBIAS,		*((LPDWORD) (&(fBias)))));   }
    TraceRenderState("shadows", m_Camera);
    MeasureRenderPhase(RenderPhase::Shadows, [this] {
#ifndef RENDER_PROJ_SHADOWS_IN_STENCIL_PASS
        if (g_Config.m_ShowProjShadows) DrawShadowsProjFast();
#else
        if (g_Config.m_SoftShadows && g_Config.m_ShowProjShadows) DrawShadowsProjFast();
#endif
        if (g_Config.m_ShowStencilShadows) DrawShadows();
        if (g_Config.m_SoftShadows && g_Config.m_ShowStencilShadows)
            CMatrixMapStatic::SortEndDrawContactShadows();
    });

    CaptureRenderPass(RenderCapturePass::Shadows);
    TraceRenderState("effects", m_Camera);
    MeasureRenderPhase(RenderPhase::Effects, [this] { DrawEffects(); });

    for (int od = 0; od<m_AD_Obj_cnt; ++od)
    {

        if (m_AD_Obj[od]->GetObjectType() == OBJECT_TYPE_FLYER && PlayerCanSee(m_AD_Obj[od]))
        {
            ((CMatrixFlyer *)m_AD_Obj[od])->DrawPropeller();
        }
    }

    //CDText::T("COL", CStr((int)GetColor(m_TraceStopPos.x, m_TraceStopPos.y)));


/*
    CHelper::Create(1,0)->Line(D3DXVECTOR3(m_TraceStopPos.x, m_TraceStopPos.y, -100),
                            D3DXVECTOR3(m_TraceStopPos.x, m_TraceStopPos.y, 100));

    D3DXVECTOR2 dir;
    if (CalcVectorToLandscape(D3DXVECTOR2(m_TraceStopPos.x, m_TraceStopPos.y), dir))

    {

        CHelper::Create(1,0)->Line(D3DXVECTOR3(m_TraceStopPos.x, m_TraceStopPos.y, 10),
                                D3DXVECTOR3(m_TraceStopPos.x, m_TraceStopPos.y, 10) + 100 * D3DXVECTOR3(dir.x, dir.y, 0));
    }
    */


    //m_Minimap.Draw();

    DrawWarFog();
    CaptureRenderPass(RenderCapturePass::Effects);
    TraceRenderState("world.end", m_Camera);
    if (EditorCapturePending()) return;
    DrawNavigationGrid();
    CMatrixProgressBar::DrawAll();
    CMultiSelection::DrawAll();
    
//#ifdef _DEBUG
//
//    {
//        static CTextureManaged *test = NULL;
//        
//        if (m_KeyDown && m_KeyScan == KEY_R)
//        {
//            if (IS_TRACE_STOP_OBJECT(m_TraceStopObj))
//            {
//                
//                if (test)
//                {
//                    test->FreeReminder();
//                    g_Cache->Destroy(test);
//                }
//
//                test = m_TraceStopObj->RenderToTexture(TEXSIZE_128);
//            }
//        }
//
//#define SME  256
//#define SZ  128
//
//        if (test)
//        {
//            struct { D3DXVECTOR4 v; float tu, tv; } v[4] = 
//            {
//                { D3DXVECTOR4(0+SME,  SZ+SME, 0.0f, 1.0f), 0,1},
//                { D3DXVECTOR4(0.0f+SME, 0.0f+SME, 0.0f, 1.0f), 0,0},
//                { D3DXVECTOR4(SZ+SME,  SZ+SME, 0.0f, 1.0f), 1,1},
//                { D3DXVECTOR4(SZ+SME, 0+SME, 0.0f, 1.0f), 1,0}
//            };
//
//            g_D3DD->SetTexture(0,test->Tex());
//
//            SetAlphaOpSelect(0, D3DTA_TEXTURE);
//            SetColorOpSelect(0, D3DTA_TEXTURE);
//            SetColorOpDisable(1);
//            
//            ASSERT_DX(g_D3DD->SetFVF(D3DFVF_XYZRHW|D3DFVF_TEX1));
//            ASSERT_DX(RenderDrawDevice()->DrawPrimitiveUP( D3DPT_TRIANGLESTRIP, 2, &v, sizeof(D3DXVECTOR4)+8 ));
//
//        }
//
//    }
//
//#endif


    // shader
    //if (m_ShadeOn)
    //{
    //    float k = (1.0f-(float(m_ShadeTime)*INVERT(SHADER_TIME)));
    //    float y = k * float(g_ScreenY) * (SHADER_PERC / 100.0f);

    //    D3DXVECTOR4 v[8] = 
    //    {
    //        D3DXVECTOR4(0.0f, y, 0.0f, 1.0f),
    //        D3DXVECTOR4(0,  0, 0.0f, 1.0f),
    //        D3DXVECTOR4(float(g_ScreenX), y, 0.0f, 1.0f),
    //        D3DXVECTOR4(float(g_ScreenX),  0, 0.0f, 1.0f),

    //        D3DXVECTOR4(0.0f, float(g_ScreenY), 0.0f, 1.0f),
    //        D3DXVECTOR4(0,  float(g_ScreenY)-y, 0.0f, 1.0f),
    //        D3DXVECTOR4(float(g_ScreenX), float(g_ScreenY), 0.0f, 1.0f),
    //        D3DXVECTOR4(float(g_ScreenX),  float(g_ScreenY)-y, 0.0f, 1.0f)

    //    };
    //    

	   // ASSERT_DX(g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR,		0x0));

    //    SetAlphaOpDisable(0);
    //    SetColorOpSelect(0, D3DTA_TFACTOR);
    //    SetColorOpDisable(1);
    //    
    //    ASSERT_DX(g_D3DD->SetFVF(D3DFVF_XYZRHW|D3DFVF_DIFFUSE));
    //    ASSERT_DX(RenderDrawDevice()->DrawPrimitiveUP( D3DPT_TRIANGLESTRIP, 2, &v, sizeof(D3DXVECTOR4) ));
    //    ASSERT_DX(RenderDrawDevice()->DrawPrimitiveUP( D3DPT_TRIANGLESTRIP, 2, &v[4], sizeof(D3DXVECTOR4) ));


    //    if (m_ShadeTimeCurrent > 3000)
    //    {
    //        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,		TRUE));
    //        float k = (float(m_ShadeTimeCurrent-3000) * INVERT(2000.0f));
    //        if (k < 0) k = 0;
    //        if (k > 1) k = 1;
    //        BYTE a = BYTE(k*255.0);
    //        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR, (a << 24)));

    //        D3DXVECTOR4 v[4] = 
    //        {
    //            D3DXVECTOR4(0,  float(g_ScreenY)-y, 0.0f, 1.0f),
    //            D3DXVECTOR4(0.0f, y, 0.0f, 1.0f),
    //            D3DXVECTOR4(float(g_ScreenX),  float(g_ScreenY)-y, 0.0f, 1.0f),
    //            D3DXVECTOR4(float(g_ScreenX), y, 0.0f, 1.0f),
    //        };

    //        SetAlphaOpSelect(0, D3DTA_TFACTOR);

    //        ASSERT_DX(RenderDrawDevice()->DrawPrimitiveUP( D3DPT_TRIANGLESTRIP, 2, &v, sizeof(D3DXVECTOR4) ));
    //        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,		FALSE));

    //    }

    //    m_Camera.SetTarget(m_ShadePosFrom + (m_ShadePosTo-m_ShadePosFrom) * k);

    //}
    
    if (IsPaused() && IS_VB(m_ShadowVB))
    {

        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,	TRUE ));
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,				D3DZB_FALSE ));
	    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,		FALSE));
	    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_SRCBLEND,			D3DBLEND_SRCALPHA));
	    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_DESTBLEND,			D3DBLEND_INVSRCALPHA));

	    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR,		0x14000000/* 0xffffffff*/));

        SetColorOpSelect(0, D3DTA_TFACTOR);
        SetAlphaOpSelect(0, D3DTA_TFACTOR);
        SetColorOpDisable(1);

	    ASSERT_DX(g_D3DD->SetFVF(D3DFVF_XYZRHW|D3DFVF_DIFFUSE));
        ASSERT_DX(g_D3DD->SetStreamSource( 0, GET_VB(m_ShadowVB), 0, sizeof(SShadowRectVertex) ));
        ASSERT_DX(RenderDrawDevice()->DrawPrimitive( D3DPT_TRIANGLESTRIP, 0, 2 ));

	    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZENABLE,				D3DZB_TRUE));
	    ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE,		TRUE));
        ASSERT_DX(g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE,	FALSE ));


    }

#if (defined _DEBUG) &&  !(defined _RELDEBUG)
    CHelper::DrawAll();
#endif


    m_DI.Draw();        // debug info
    

    if (m_DialogModeName)
    {
        if (wcscmp(m_DialogModeName, TEMPLATE_DIALOG_MENU) == 0)
        {
            m_DialogModeHints.Buff<CMatrixHint *>()[0]->DrawNow();
        }
    }

    g_IFaceList->Render();
    CMatrixProgressBar::DrawAllClones();
    CMatrixHint::DrawAll();

    //_________________________________________________________________________________________________

    if (FLAG(m_Flags, MMFLAG_TRANSITION))
    {
        m_Transition.Render();
    }

    //_________________________________________________________________________________________________

    DrawFormationHud();
    m_DI.DrawResourceHud();
    m_DI.DrawMissingAssetsNotice();
    m_Cursor.Draw();
}

void CMatrixMap::Takt(int step)
{
    DTRACE();


    float fstep = float(step);

    m_SkyAngle += m_SkyDeltaAngle * step;

    int i;

    DCP();

    CMatrixMapStatic::SortEndGraphicTakt(step);

    DCP();

	int cnt = m_VisibleGroupsCount;
	CMatrixMapGroup * * md=m_VisibleGroups;
	while((cnt--)>0)
    {
        (*(md++))->GraphicTakt(step);
	}

    DCP();

    CSkinManager::Takt(fstep);
    DCP();
    m_Water->Takt(step);
    DCP();
    m_Cursor.Takt(step);
    DCP();
    m_DI.Takt(step);
    DCP();

    for (i = 0; i<m_EffectSpawnersCnt; ++i)
    {
        m_EffectSpawners[i].Takt(fstep);
    }
    DCP();
    RemoveEffectSpawnerByTime();
    DCP();


    //SETFLAG(m_Flags,MMFLAG_EFF_TAKT);
    for (PCMatrixEffect e = m_EffectsFirst; e != NULL;)
    {

#ifdef DEAD_PTR_SPY_ENABLE
        CMatrixEffect *deade = (CMatrixEffect *)DeadPtr::get_dead_mem(e);
        if (deade)
        {
            _asm int 3
        }
#endif
#ifdef DEAD_CLASS_SPY_ENABLE
        CMatrixEffectLandscapeSpot *spot = (CMatrixEffectLandscapeSpot *)e->DCS_GetDeadBody();
        if (spot)
        {
            _asm int 3

        }

#endif

        m_EffectsNextTakt = e->m_Next;
    DCP();
        e->Takt(fstep);
    DCP();
        e = m_EffectsNextTakt;
    }
    DCP();
    //RESETFLAG(m_Flags,MMFLAG_EFF_TAKT);

    //// some effects must be removed
    //while (m_Effects2RemoveFirst)
    //{
    //    PCMatrixEffect e = m_Effects2RemoveFirst;

    //   
    //    // delete from base effect list
    //    LIST_DEL(e, m_EffectsFirst, m_EffectsLast, m_Prev, m_Next);

    //    //remove from death list
    //    LIST_DEL(e, m_Effects2RemoveFirst, m_Effects2RemoveLast, m_PrevDel, m_NextDel);

    //    e->Release();
    //}

    DCP();
    m_Minimap.Takt(fstep);
    DCP();

    CSound::Takt();

    //{
    //    typedef CBillboard *PCBillboard;
    //    static bool inited = false;
    //    static PCBillboard ar[8192];
    //    static int bn = 3024;
    //    if (!inited)
    //    {
    //        D3DXVECTOR3 pos(300,100,30);
    //        float a = 0;
    //        float r = 30;
    //        for (int i=0; i<bn; ++i)
    //        {
    //            float sn, cs;
    //            SinCos(a, &sn, &cs);

    //            ar[i] = HNew(g_CacheHeap) CBillboard(TRACE_PARAM_CALL pos + D3DXVECTOR3(sn*r,cs*r,0), 3, a,0xFF400401, false, CMatrixEffect::GetBBTex(BBT_SMOKE));

    //            a += GRAD2RAD(1);
    //            r += 0.05f;
    //            pos.z += 0.05f;
    //        }

    //        inited = true;
    //    }
    //    for (int i=0; i<bn; ++i)
    //    {
    //        ar[i]->Sort(m_Camera.GetViewMatrix());
    //    }
    //}

    DCP();
}


bool    CMatrixMap::FindObjects(const D3DXVECTOR2 &pos, float radius, float oscale, DWORD mask, CMatrixMapStatic *skip, ENUM_OBJECTS2D callback, DWORD user)
{
#ifdef _DEBUG
    static int intercount = 0;


    ++intercount;
    if (intercount != 1)
    {
        ERROR_S(L"CMatrixMap::FindObjects cannot be called recursively");
    }
#endif


    bool hit = false;

    D3DXVECTOR2 vmin(pos.x-radius,pos.y-radius), vmax(pos.x+radius,pos.y+radius);

	int minx1, miny1, maxx1, maxy1;

    const float groupsize = GLOBAL_SCALE * MAP_GROUP_SIZE;
    const float obr_groupsize = 1.0f/groupsize ;

	minx1=TruncFloat(vmin.x * obr_groupsize);
	miny1=TruncFloat(vmin.y * obr_groupsize);

	maxx1=TruncFloat(vmax.x * obr_groupsize);
	maxy1=TruncFloat(vmax.y * obr_groupsize);
    if (maxx1<minx1) {  maxx1 ^= minx1; minx1 ^= maxx1; maxx1 ^= minx1; }
    if (maxy1<miny1) {  maxy1 ^= miny1; miny1 ^= maxy1; maxy1 ^= miny1; }
    ++maxx1;
    ++maxy1;

    ++m_IntersectFlagFindObjects;

    if (minx1 < 0)
    {
        minx1 = 0;
        if (0 > maxx1) goto skip;
    }
    if (maxx1 >= m_GroupSize.x)
    {
        maxx1 = m_GroupSize.x - 1;
        if (maxx1 < minx1) goto skip;
    }
    if (miny1 < 0)
    {
        miny1 = 0;
        if (0 > maxy1) goto skip;
    }
    if (maxy1 >= m_GroupSize.y)
    {
        maxy1 = m_GroupSize.y - 1;
        if (maxy1 < miny1) goto skip;
    }

    for (int x = minx1; x<=maxx1; ++x)
    {
        for (int y = miny1; y<=maxy1; ++y)
        {
            PCMatrixMapGroup g = GetGroupByIndex(x,y);
            if (g == NULL) continue;
            int i = 0;
            CMatrixMapStatic *ms;
            CMatrixMapStatic *ms2 = NULL;
            for(;;)
            {
                if (ms2 == NULL)
                {
                    ms = g->FindObjectAny(mask,pos,radius,oscale,i);
                } else
                {
                    ms = ms2;
                    ms2 = NULL;
                }
                if (ms == NULL) break;


                if (ms->m_IntersectFlagFindObjects == m_IntersectFlagFindObjects) continue;
                ms->m_IntersectFlagFindObjects = m_IntersectFlagFindObjects;

                if (ms == skip) continue;
                if (ms->IsFlyer())
                {
                    ms2 = ((CMatrixFlyer *)ms)->GetCarryingRobot();
                    if (ms2 != NULL)
                    {
                        float dist = D3DXVec2Length(&(*(D3DXVECTOR2 *)&ms2->GetGeoCenter() - pos)) - ms2->GetRadius()*oscale;
                        if (dist >= radius)
                        {
                            ms2 = NULL;
                        }
                    }
                }
                
                hit = true;
                if(callback)
                {
                    if (!callback(pos, ms, user))
                    {
#ifdef _DEBUG
    --intercount;
#endif

                        return hit;
                    }
                } else
                {
#ifdef _DEBUG
    --intercount;
#endif

                    return true;
                }

            }
        }
    }

skip:;
    for (int od = 0; od < m_AD_Obj_cnt; ++od)
    {
        if (m_AD_Obj[od]->m_IntersectFlagFindObjects != m_IntersectFlagFindObjects)
        {
            m_AD_Obj[od]->m_IntersectFlagFindObjects = m_IntersectFlagFindObjects;

            CMatrixMapStatic *msa[2];
            int mscnt = 1;
            msa[0] = m_AD_Obj[od];

            for(;;)
            {
                if (mscnt == 0) break;
                CMatrixMapStatic *ms = msa[0];
                if (mscnt == 2) msa[0] = msa[1];
                mscnt--;

                if (ms->GetObjectType() == OBJECT_TYPE_ROBOTAI)
                {
                    if (((CMatrixRobot *)ms)->m_CurrState == ROBOT_DIP) continue;
                    if ((mask & TRACE_ROBOT) == 0) continue;
                } else
                if (ms->GetObjectType() == OBJECT_TYPE_FLYER)
                {
                    msa[mscnt] = ((CMatrixFlyer *)ms)->GetCarryingRobot();
                    if (msa[mscnt] != NULL)
                    {
                        float dist = D3DXVec2Length(&(*(D3DXVECTOR2 *)&msa[mscnt]->GetGeoCenter() - pos)) - msa[mscnt]->GetRadius()*oscale;
                        if (dist < radius)
                        {
                            mscnt++;
                        }
                    }
                    if ((mask & TRACE_FLYER) == 0) continue;
                    float dist = D3DXVec2Length(&(*(D3DXVECTOR2 *)&ms->GetGeoCenter() - pos)) - ms->GetRadius()*oscale;
                    if (dist >= radius)
                    {
                        continue;
                    }

                }

                if (ms == skip) continue;

                hit = true;
                if(callback)
                {
                    if (!callback(pos, ms, user))
                    {
#ifdef _DEBUG
    --intercount;
#endif

                        return hit;
                    }
                } else
                {
#ifdef _DEBUG
    --intercount;
#endif

                    return true;
                }

            }

        }
    }


#ifdef _DEBUG
    --intercount;
#endif
    return hit;
}


bool    CMatrixMap::FindObjects(const D3DXVECTOR3 &pos, float radius, float oscale, DWORD mask, CMatrixMapStatic *skip, ENUM_OBJECTS callback, DWORD user)
{
#ifdef _DEBUG
    static int intercount = 0;


    ++intercount;
    if (intercount != 1)
    {
        ERROR_S(L"CMatrixMap::FindObjects cannot be called recursively");
    }
#endif


    bool hit = false;

    D3DXVECTOR2 vmin(pos.x-radius,pos.y-radius), vmax(pos.x+radius,pos.y+radius);

	int minx1, miny1, maxx1, maxy1;

    const float groupsize = GLOBAL_SCALE * MAP_GROUP_SIZE;
    const float obr_groupsize = 1.0f/groupsize ;

	minx1=TruncFloat(vmin.x * obr_groupsize);
	miny1=TruncFloat(vmin.y * obr_groupsize);

	maxx1=TruncFloat(vmax.x * obr_groupsize);
	maxy1=TruncFloat(vmax.y * obr_groupsize);
    if (maxx1<minx1) {  maxx1 ^= minx1; minx1 ^= maxx1; maxx1 ^= minx1; }
    if (maxy1<miny1) {  maxy1 ^= miny1; miny1 ^= maxy1; maxy1 ^= miny1; }
    ++maxx1;
    ++maxy1;

    ++m_IntersectFlagFindObjects;

    if (minx1 < 0)
    {
        minx1 = 0;
        if (0 > maxx1) goto skip;
    }
    if (maxx1 >= m_GroupSize.x)
    {
        maxx1 = m_GroupSize.x - 1;
        if (maxx1 < minx1) goto skip;
    }
    if (miny1 < 0)
    {
        miny1 = 0;
        if (0 > maxy1) goto skip;
    }
    if (maxy1 >= m_GroupSize.y)
    {
        maxy1 = m_GroupSize.y - 1;
        if (maxy1 < miny1) goto skip;
    }

    for (int x = minx1; x<=maxx1; ++x)
    {
        for (int y = miny1; y<=maxy1; ++y)
        {
            PCMatrixMapGroup g = GetGroupByIndex(x,y);
            if (g == NULL) continue;
            int i = 0;
            CMatrixMapStatic *ms;
            CMatrixMapStatic *ms2 = NULL;
            for(;;)
            {
                if (ms2 == NULL)
                {
                    ms = g->FindObjectAny(mask, pos,radius,oscale,i);
                } else
                {
                    ms = ms2;
                    ms2 = NULL;
                }
                if (ms == NULL) break;


                if (ms->m_IntersectFlagFindObjects == m_IntersectFlagFindObjects) continue;
                ms->m_IntersectFlagFindObjects = m_IntersectFlagFindObjects;

                if (ms == skip) continue;
                if (ms->GetObjectType() == OBJECT_TYPE_FLYER)
                {
                    ms2 = ((CMatrixFlyer *)ms)->GetCarryingRobot();
                    if (ms2 != NULL)
                    {
                        float dist = D3DXVec3Length(&(ms2->GetGeoCenter() - pos)) - ms2->GetRadius()*oscale;
                        if (dist >= radius)
                        {
                            ms2 = NULL;
                        }
                    }
                }
                
                hit = true;
                if(callback)
                {
                    if (!callback(pos, ms, user))
                    {
#ifdef _DEBUG
    --intercount;
#endif

                        return hit;
                    }
                } else
                {
#ifdef _DEBUG
    --intercount;
#endif

                    return true;
                }

            }
        }
    }

skip:;
    for (int od = 0; od < m_AD_Obj_cnt; ++od)
    {
        if (m_AD_Obj[od]->m_IntersectFlagFindObjects != m_IntersectFlagFindObjects)
        {
            m_AD_Obj[od]->m_IntersectFlagFindObjects = m_IntersectFlagFindObjects;

            CMatrixMapStatic *msa[2];
            int mscnt = 1;
            msa[0] = m_AD_Obj[od];

            for(;;)
            {
                if (mscnt == 0) break;
                CMatrixMapStatic *ms = msa[0];
                if (mscnt == 2) msa[0] = msa[1];
                mscnt--;

                if (ms->IsRobot())
                {
                    if (((CMatrixRobot *)ms)->m_CurrState == ROBOT_DIP) continue;
                    if ((mask & TRACE_ROBOT) == 0) continue;
                } else
                if (ms->IsFlyer())
                {

                    msa[mscnt] = ((CMatrixFlyer *)ms)->GetCarryingRobot();
                    if (msa[mscnt] != NULL)
                    {
                        float dist = D3DXVec3Length(&(msa[mscnt]->GetGeoCenter() - pos)) - msa[mscnt]->GetRadius()*oscale;
                        if (dist < radius)
                        {
                            mscnt++;
                        }
                    }
                    if ((mask & TRACE_FLYER) == 0) continue;

                    float dist = D3DXVec3Length(&(ms->GetGeoCenter() - pos)) - ms->GetRadius()*oscale;
                    if (dist >= radius)
                    {
                        continue;
                    }
                }

                if (ms == skip) continue;

                hit = true;
                if(callback)
                {
                    if (!callback(pos, ms, user))
                    {
#ifdef _DEBUG
    --intercount;
#endif

                        return hit;
                    }
                } else
                {
#ifdef _DEBUG
    --intercount;
#endif

                    return true;
                }

            }

        }
    }


    if (mask & TRACE_FLYER)
    {
        for (size_t i = 0; i < m_ProducedFlyers.size();)
        {
            auto *flyer = m_ProducedFlyers[i++];
            if (flyer == skip || flyer->IsDIP() ||
                flyer->m_IntersectFlagFindObjects == m_IntersectFlagFindObjects) continue;
            const float reach = radius + flyer->GetRadius() * oscale;
            const D3DXVECTOR3 offset = flyer->GetGeoCenter() - pos;
            if (reach <= 0.f || D3DXVec3LengthSq(&offset) >= POW2(reach)) continue;

            flyer->m_IntersectFlagFindObjects = m_IntersectFlagFindObjects;
            hit = true;
            if (!callback || !callback(pos, flyer, user)) break;
            // A damage callback may remove this flyer and swap the final entry into its slot.
            if (i <= m_ProducedFlyers.size() && m_ProducedFlyers[i - 1] != flyer) --i;
        }
    }


#ifdef _DEBUG
    --intercount;
#endif
    return hit;
}


#ifdef _DEBUG
void CMatrixMap::SubEffect(SDebugCallInfo &from, PCMatrixEffect e)
#else
void CMatrixMap::SubEffect(PCMatrixEffect e)
#endif
{
    DTRACE();
    if (e->IsDIP()) return; // already under destruction

#ifdef _DEBUG
    if (e->GetType() == EFFECT_LANDSCAPE_SPOT)
    {
        ((CMatrixEffectLandscapeSpot *)e)->BeforeRelease(from._file, from._line);
    }
#endif

    if (e->m_Next == NULL && e->m_Prev == NULL && m_EffectsFirst != e)
    {
        // effect not in list
        e->Release();
    } else
    {
//        if (FLAG(m_Flags, MMFLAG_EFF_TAKT))
//        {
//            if (!(e->m_PrevDel==NULL && e->m_NextDel==NULL && e!=m_Effects2RemoveFirst)) return; // already dead
//            // effect takt in progress. just put effect to dead list
//            LIST_ADD(e, m_Effects2RemoveFirst, m_Effects2RemoveLast, m_PrevDel, m_NextDel);
//            e->Unconnect();
//
////#ifdef _DEBUG
////            DM("aaaaaaa","del: " + CStr(int(e->GetType())) + " from " + from._file + ":" + from._line);
////#endif
//
//        } else
        {
            if (m_EffectsNextTakt == e)
            {
                m_EffectsNextTakt = e->m_Next;
            }

            LIST_DEL(e, m_EffectsFirst, m_EffectsLast, m_Prev, m_Next);
            e->Release();
        }
        --m_EffectsCnt;
    }

#ifdef _DEBUG
    CDText::T("E", CStr(m_EffectsCnt));
#endif
}

//bool CMatrixMap::IsEffect(PCMatrixEffect e)
//{
//    DTRACE();
//    //for (int i=0; i<m_EffectsCnt; ++i)
//    //{
//    //    if (m_Effects[i] == e)
//    //    {
//    //        return true;
//    //    }
//    //}
//    //return false;
//    return m_Effects.Get(PTR2KEY(e),NULL);
//}

void CMatrixMap::RemoveEffectSpawnerByObject(CMatrixMapStatic *ms)
{
    int i = 0;
    while (i < m_EffectSpawnersCnt)
    {
        if (m_EffectSpawners[i].GetUnder() == ms)
        {
            m_EffectSpawners[i].~CEffectSpawner();
            --m_EffectSpawnersCnt;
            if (i == m_EffectSpawnersCnt) { return; }
            m_EffectSpawners[i] = m_EffectSpawners[m_EffectSpawnersCnt];
            continue;

        }
        ++i;
    }
}

void CMatrixMap::RemoveEffectSpawnerByTime(void)
{
    int i = 0;
    while (i < m_EffectSpawnersCnt)
    {
        if (m_EffectSpawners[i].OutOfTime()) break; 
        ++i;
    }
    if (i >= m_EffectSpawnersCnt) return;

    m_EffectSpawners[i].~CEffectSpawner();
    --m_EffectSpawnersCnt;
    if (i == m_EffectSpawnersCnt) { return; }
    m_EffectSpawners[i] = m_EffectSpawners[m_EffectSpawnersCnt];
}


void CMatrixMap::AddEffectSpawner(float x, float y, float z, int ttl, const CWStr &par)
{
    SpawnEffectSmoke smoke;
    SpawnEffectFire  fire;
    SpawnEffectSound  sound;
    SpawnEffectLightening  lightening;

    SpawnEffectProps * props = &smoke;

    int parcnt = par.GetCountPar(L",");
    if (parcnt < 3) return;
    parcnt-=3;

    int minper = par.GetIntPar(1,L",");
    int maxper = par.GetIntPar(2,L",");

    int idx = 3;

    m_EffectSpawners = (CEffectSpawner *)HAllocEx(m_EffectSpawners, sizeof(CEffectSpawner) * (m_EffectSpawnersCnt + 1), g_MatrixHeap);

    EEffectSpawnerType type = (EEffectSpawnerType)par.GetIntPar(0,L",");

    bool light_need_action = false;

    switch (type)
    {
    case EST_SMOKE:
        {
            smoke.m_Type = EFFECT_SMOKE;


            smoke.m_ttl = (float)par.GetDoublePar(idx++,L",");
            smoke.m_puffttl = (float)par.GetDoublePar(idx++,L",");
            smoke.m_spawntime = (float)par.GetDoublePar(idx++,L",");
            smoke.m_intense = par.GetTrueFalsePar(idx++,L",");
            smoke.m_speed = (float)par.GetDoublePar(idx++,L",");
            smoke.m_color = par.GetStrPar(idx++,L",").GetHexUnsigned();
            
            break;

        }
    case EST_FIRE:
        {
            props = &fire;

            fire.m_Type = EFFECT_FIRE;

            fire.m_ttl = (float)par.GetDoublePar(idx++,L",");
            fire.m_puffttl = (float)par.GetDoublePar(idx++,L",");
            fire.m_spawntime = (float)par.GetDoublePar(idx++,L",");
            fire.m_intense = par.GetTrueFalsePar(idx++,L",");
            fire.m_speed = (float)par.GetDoublePar(idx++,L",");
            fire.m_dispfactor = (float)par.GetDoublePar(idx++,L",");

            break;
        }
    case EST_SOUND:
        {
            props = &sound;

            sound.m_Type = EFFECT_UNDEFINED;

            sound.m_vol0 = (float)par.GetDoublePar(idx++,L",");
            sound.m_vol1 = (float)par.GetDoublePar(idx++,L",");
            sound.m_pan0 = (float)par.GetDoublePar(idx++,L",");
            sound.m_pan1 = (float)par.GetDoublePar(idx++,L",");
            sound.m_attn = (float)par.GetDoublePar(idx++,L",");
            //sound.m_looped = par.GetTrueFalsePar(idx++,L",");

            CWStr nam(par.GetStrPar(idx++, L","), g_CacheHeap);
            if (nam.GetLen() > (sizeof(sound.m_name)/sizeof(sound.m_name[0])))
            {
                ERROR_S(L"Effect spawner: sound name too long!");
            }

            memcpy(sound.m_name, nam.Get(), (nam.GetLen()+1) * sizeof(wchar));
            

            break;
        }
    case EST_LIGHTENING:
        {
            props = &lightening;
            lightening.m_Type = EFFECT_LIGHTENING;

            lightening.m_Tag = HNew(g_MatrixHeap) CWStr(g_MatrixHeap);
            
            *lightening.m_Tag = par.GetStrPar(idx++,L",");

            
            lightening.m_ttl = (float)par.GetDoublePar(idx++,L",");
            lightening.m_Color = par.GetStrPar(idx++,L",").GetHexUnsigned();
            lightening.m_Width = -(float)par.GetDoublePar(idx++,L","); // set negative width. it means that m_Tag used instead of m_Pair;
            lightening.m_Dispers = (float)par.GetDoublePar(idx++,L",");

            // seek tag
            int bla = m_EffectSpawnersCnt-1;
            while (bla >= 0)
            {
                if (m_EffectSpawners[bla].Props()->m_Type == EFFECT_LIGHTENING)
                {
                    SpawnEffectLightening *l = (SpawnEffectLightening *)m_EffectSpawners[bla].Props();
                    if (l->m_Width < 0)
                    {
                        if (*l->m_Tag == *lightening.m_Tag)
                        {
                            NEG_FLOAT(l->m_Width);
                            NEG_FLOAT(lightening.m_Width);

                            HDelete(CWStr, l->m_Tag, g_MatrixHeap);
                            HDelete(CWStr, lightening.m_Tag, g_MatrixHeap);
                            lightening.m_Pair = l;


                            lightening.m_Dispers = -1; // me - non host

                            light_need_action = true;
                        }

                    }
                }
                --bla;
            }

            break;
        }
    default:
        ERROR_E;
    };

    props->m_Pos.x = x;
    props->m_Pos.y = y;
    props->m_Pos.z = z;


    m_EffectSpawners[m_EffectSpawnersCnt].CEffectSpawner::CEffectSpawner(minper, maxper, ttl, props);


    if (light_need_action)
    {
        SpawnEffectLightening *l = (SpawnEffectLightening *)m_EffectSpawners[m_EffectSpawnersCnt].Props();
        l->m_Pair->m_Pair = l;
    }


    ++m_EffectSpawnersCnt;

}

void    CMatrixMap::LeaveDialogMode(void)
{
    if (m_DialogModeName == NULL) return;

    if (0==wcscmp(m_DialogModeName, TEMPLATE_DIALOG_MENU))
    {
        m_DialogModeHints.Buff<CMatrixHint *>()[0]->SoundOut();
    }

    RESETFLAG(m_Flags, MMFLAG_DIALOG_MODE);
    Pause(false);
    DWORD *a = m_DialogModeHints.Buff<DWORD>();
    DWORD *b = m_DialogModeHints.BuffEnd<DWORD>();
    for (;a<b;++a)
    {
        ((CMatrixHint *)(*a))->Release();
    }

    m_DialogModeHints.Clear();
    g_IFaceList->HideHintButtons();
    m_DialogModeName = NULL;

}

static void OkHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
}
static void OkJustExitHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    SETFLAG(g_Flags, GFLAG_EXITLOOP);
}
static void OkExitWinHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    g_ExitState = 3;

    SETFLAG(g_MatrixMap->m_Flags, MMFLAG_STAT_DIALOG);
    //SETFLAG(g_Flags, GFLAG_EXITLOOP);
}
static void OkExitLooseHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    g_ExitState = 2;
    SETFLAG(g_MatrixMap->m_Flags, MMFLAG_STAT_DIALOG);
    //SETFLAG(g_Flags, GFLAG_EXITLOOP);
}
static void OkExitHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    g_ExitState = 1;
    SETFLAG(g_MatrixMap->m_Flags, MMFLAG_STAT_DIALOG);
    //SETFLAG(g_Flags, GFLAG_EXITLOOP);
}
static void OkSurrenderHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    g_ExitState = 4;
    SETFLAG(g_MatrixMap->m_Flags, MMFLAG_STAT_DIALOG);

    for (int i=0;i<g_MatrixMap->m_SideCnt;++i)
    {
        CMatrixSideUnit *su = g_MatrixMap->m_Side + i;
        if (su->GetStatus() == SS_ACTIVE && su != g_MatrixMap->GetPlayerSide())
        {
            su->SetStatValue(STAT_TIME, -su->GetStatValue(STAT_TIME));
        }
    }
    //SETFLAG(g_Flags, GFLAG_EXITLOOP);
}
static void OkResetHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    g_MatrixMap->Restart();
    //g_ExitState = 4;
    //SETFLAG(g_Flags, GFLAG_EXITLOOP);
}
void ConfirmCancelHandler(void)
{
    CMatrixHint *h = (CMatrixHint *)g_MatrixMap->m_DialogModeHints.Buff<DWORD>()[1];
    g_MatrixMap->m_DialogModeHints.SetLenNoShrink(g_MatrixMap->m_DialogModeHints.Len()-sizeof(DWORD));
    h->Release();

    g_IFaceList->EnableMainMenuButton(HINT_CANCEL_MENU);
    g_IFaceList->EnableMainMenuButton(HINT_CONTINUE);
    g_IFaceList->EnableMainMenuButton(HINT_SURRENDER);
    g_IFaceList->EnableMainMenuButton(HINT_RESET);
    g_IFaceList->EnableMainMenuButton(HINT_EXIT);


    g_IFaceList->HideHintButton(HINT_OK);
    g_IFaceList->HideHintButton(HINT_CANCEL);

}



static void CreateConfirmation(const wchar *hint, DialogButtonHandler handler)
{
    
    g_IFaceList->DisableMainMenuButton(HINT_CANCEL_MENU);
    g_IFaceList->DisableMainMenuButton(HINT_CONTINUE);
    g_IFaceList->DisableMainMenuButton(HINT_SURRENDER);
    g_IFaceList->DisableMainMenuButton(HINT_RESET);
    g_IFaceList->DisableMainMenuButton(HINT_EXIT);


    g_MatrixMap->m_DialogModeHints.Pointer(g_MatrixMap->m_DialogModeHints.Len());

    CMatrixHint *h = CMatrixHint::Build(CWStr(hint,g_CacheHeap), hint);
    int ww = (g_ScreenX - h->m_Width) / 2;
    int hh = (g_ScreenY - h->m_Height) / 2 - Float2Int(float(g_ScreenY)*0.09f);
    h->Show(ww, hh);

    if (h->GetCopyPosCnt() > 0)
    {
        int x = h->m_PosX + h->GetCopyPos(0).x;
        int y = h->m_PosY + h->GetCopyPos(0).y;
        g_IFaceList->CreateHintButton(x,y,HINT_OK, handler);

    }
    if (h->GetCopyPosCnt() > 1)
    {
        int x = h->m_PosX + h->GetCopyPos(1).x;
        int y = h->m_PosY + h->GetCopyPos(1).y;
        g_IFaceList->CreateHintButton(x,y,HINT_CANCEL, ConfirmCancelHandler);
    } 

    g_MatrixMap->m_DialogModeHints.Dword((DWORD)h);

}

void ExitRequestHandler(void)
{
    CreateConfirmation(TEMPLATE_DIALOG_EXIT, OkExitHandler);
}

void ResetRequestHandler(void)
{
    CreateConfirmation(TEMPLATE_DIALOG_RESET, OkResetHandler);
}

void HelpRequestHandler(void)
{
    g_MatrixMap->LeaveDialogMode();
    CWStr fn(g_CacheHeap);
    if (CFile::FileExist(fn,L"Manual.exe"))
    {
        PROCESS_INFORMATION  pi0;
        STARTUPINFOA         si0;

        ZeroMemory( &si0, sizeof(si0) );
        si0.cb = sizeof(si0);
        ZeroMemory( &pi0, sizeof(pi0) );

        CreateProcess("Manual.exe", "", NULL, NULL, FALSE, 0, NULL, NULL, &si0, &pi0);

        ShowWindow(g_Wnd, SW_MINIMIZE);

        CloseHandle( pi0.hProcess );
        CloseHandle( pi0.hThread );

    }

}

void SurrenderRequestHandler(void)
{
    CreateConfirmation(TEMPLATE_DIALOG_SURRENDER, OkSurrenderHandler);
}

void    CMatrixMap::EnterDialogMode(const wchar *hint_i)
{
    if (m_PauseHint)
    {
        m_PauseHint->Release();
        m_PauseHint = NULL;
    }
    LeaveDialogMode();
    Pause(true);
    SETFLAG(m_Flags, MMFLAG_DIALOG_MODE);
    m_DialogModeName = hint_i;

    if (0!=wcscmp(hint_i, TEMPLATE_DIALOG_BEGIN))
    {
        g_MatrixMap->GetPlayerSide()->PLDropAllActions();
    }

    m_DialogModeHints.Pointer(m_DialogModeHints.Len());

    CBlockPar *bp = g_MatrixData->BlockGet(PAR_TEMPLATES);

    int cnt = bp->ParCount();

    int ww = 20;
    int hh = 62;

    const wchar *hint = hint_i;
    if (0==wcscmp(hint_i, TEMPLATE_DIALOG_STATISTICS_D))
    {
        hint = TEMPLATE_DIALOG_STATISTICS;
    }

    for (int i=0;i<cnt;++i)
    {
        if (bp->ParGetName(i) == hint)
        {

            CWStr templ(bp->ParGet(i), g_CacheHeap);
            CWStr templ2(g_CacheHeap);
            if (templ[0] == '|') continue;

            int ii = i + 1;
            for (;ii<cnt;++ii)
            {
                if (bp->ParGetName(ii) == hint)
                {
                    templ2 = bp->ParGet(ii);
                    if (templ2[0] == '|') templ += templ2;
                }
            }

            CMatrixHint *h = CMatrixHint::Build(templ, g_MatrixData->BlockGet(PAR_REPLACE), hint);

            if (0==wcscmp(hint, TEMPLATE_DIALOG_MENU))
            {
                h->m_PosX = (g_ScreenX - h->m_Width) / 2;
                h->m_PosY = (g_ScreenY - h->m_Height) / 2 - Float2Int(float(g_ScreenY)*0.09f);
                h->SetVisible(false);
                h->SoundIn();
            } else if (0==wcscmp(hint, TEMPLATE_DIALOG_STATISTICS))
            {
                h->m_PosX = (g_ScreenX - h->m_Width) / 2;
                h->m_PosY = (g_ScreenY - h->m_Height) / 2 - Float2Int(float(g_ScreenY)*0.09f);
                h->SetVisible(true);

            } else
            {
                h->Show(ww, hh);
            }

            

            if (h->GetCopyPosCnt() > 0)
            {
                int x = h->m_PosX + h->GetCopyPos(0).x;
                int y = h->m_PosY + h->GetCopyPos(0).y;

                if (0==wcscmp(hint, TEMPLATE_DIALOG_MENU))
                {
                    g_IFaceList->CreateHintButton(x,y,HINT_CONTINUE, OkHandler);

                } else if (0==wcscmp(hint, TEMPLATE_DIALOG_WIN))
                {
                    g_IFaceList->CreateHintButton(x,y,HINT_OK, OkExitWinHandler);

                } else if (0==wcscmp(hint, TEMPLATE_DIALOG_LOOSE))
                {
                    g_IFaceList->CreateHintButton(x,y,HINT_OK, OkExitLooseHandler);

                } else if (0==wcscmp(hint, TEMPLATE_DIALOG_STATISTICS))
                {
                    if (0==wcscmp(hint_i, TEMPLATE_DIALOG_STATISTICS_D))
                    {
                        g_IFaceList->CreateHintButton(x,y,HINT_OK, OkHandler);
                    } else
                    {
                        g_IFaceList->CreateHintButton(x,y,HINT_OK, OkJustExitHandler);
                    }
                } else
                {
                    g_IFaceList->CreateHintButton(x,y,HINT_OK, OkHandler);
                }
            }
            if (h->GetCopyPosCnt() > 1)
            {
                int x = h->m_PosX + h->GetCopyPos(1).x;
                int y = h->m_PosY + h->GetCopyPos(1).y;
                g_IFaceList->CreateHintButton(x,y,HINT_RESET, ResetRequestHandler);
            } 
            if (h->GetCopyPosCnt() > 2)
            {
                int x = h->m_PosX + h->GetCopyPos(2).x;
                int y = h->m_PosY + h->GetCopyPos(2).y;
                g_IFaceList->CreateHintButton(x,y,HINT_HELP, HelpRequestHandler);
            } 
            if (h->GetCopyPosCnt() > 3)
            {
                int x = h->m_PosX + h->GetCopyPos(3).x;
                int y = h->m_PosY + h->GetCopyPos(3).y;
                g_IFaceList->CreateHintButton(x,y,HINT_SURRENDER, SurrenderRequestHandler);
            } 
            if (h->GetCopyPosCnt() > 4)
            {
                int x = h->m_PosX + h->GetCopyPos(4).x;
                int y = h->m_PosY + h->GetCopyPos(4).y;
                g_IFaceList->CreateHintButton(x,y,HINT_EXIT, ExitRequestHandler);
            } 
            if (h->GetCopyPosCnt() > 5)
            {
                int x = h->m_PosX + h->GetCopyPos(5).x;
                int y = h->m_PosY + h->GetCopyPos(5).y;
                g_IFaceList->CreateHintButton(x,y,HINT_CANCEL_MENU, OkHandler);
            }



            ww += h->m_Width + 20;
            m_DialogModeHints.Dword((DWORD)h);
        }
    }

}

void CMatrixMap::RestoreMusicVolume(void)
{
    if (!g_RangersInterface) return;
    SETFLAG(m_Flags, MMFLAG_MUSIC_VOL_CHANGING);
    m_TargetMusicVolume = m_StoreCurrentMusicVolume;
}

void CMatrixMap::SetMusicVolume(float vol)
{
    if (!g_RangersInterface) return;
    
    if (FLAG(m_Flags, MMFLAG_MUSIC_VOL_CHANGING))
    {
        m_StoreCurrentMusicVolume = m_TargetMusicVolume;
    } else
    {
        SETFLAG(m_Flags, MMFLAG_MUSIC_VOL_CHANGING);
        m_StoreCurrentMusicVolume = g_RangersInterface->m_MusicVolumeGet();
    }
    m_TargetMusicVolume = vol;
}

void    CMatrixMap::ShowPortrets(void)
{
    int n = 0;
    SETFLAG(g_MatrixMap->m_Flags, MMFLAG_SHOWPORTRETS);

    CMatrixMapStatic ** sb = m_AllObjects.Buff<CMatrixMapStatic *>();
    CMatrixMapStatic ** se = m_AllObjects.BuffEnd<CMatrixMapStatic *>();
    for (;sb<se;++sb)
    {
        if ((*sb)->GetObjectType() == OBJECT_TYPE_MAPOBJECT && ((CMatrixMapObject *)(*sb))->m_BehFlag == BEHF_PORTRET)
        {
            ((CMatrixMapObject *)(*sb))->m_PrevStateRobotsInRadius = ++n;
            ((CMatrixMapObject *)(*sb))->RChange(MR_Graph);
        }

    }

}


//void    CMatrixMap::BeginDieSequence(void)
//{
//    m_ShadeOn = true;
//    m_ShadeTime = SHADER_TIME;
//    m_ShadeTimeCurrent = 0;
//
//    m_ShadePosFrom = m_Camera.GetTarget();
//
//    m_ShadePosTo  = m_ShadePosFrom ; //GetPlayerSide()->GetFlyer()->GetPos();
//    m_ShadeInterfaceColor = m_Minimap.GetColor();
//}

bool CMatrixMap::IsTraceNonPlayerObj()
{   
    if(
        IS_TRACE_STOP_OBJECT(g_MatrixMap->m_TraceStopObj) &&
        (g_MatrixMap->m_TraceStopObj->IsRobot() || 
        g_MatrixMap->m_TraceStopObj->IsBuilding() ||
        g_MatrixMap->m_TraceStopObj->IsCannon() ||
        g_MatrixMap->m_TraceStopObj->GetObjectType() == OBJECT_TYPE_FLYER ||
        g_MatrixMap->m_TraceStopObj->IsSpecial()) && 
        AreBattleOpponents(PlayerSideId(), g_MatrixMap->m_TraceStopObj->GetSide())
        ) return true;

    return false;
}



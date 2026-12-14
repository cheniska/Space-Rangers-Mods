// MatrixGame - SR2 Planetary battles engine
// Copyright (C) 2012, Elemental Games, Katauri Interactive, CHK-Games
// Licensed under GPLv2 or any later version
// Refer to the LICENSE file included

#include "stdafx.h"
#include "MatrixMissingAsset.hpp"
#include "MatrixTerSurface.hpp"
#include "MatrixMap.hpp"
#include "MatrixRenderPipeline.hpp"
#include <algorithm>

CBigIB                                      *CTerSurface::m_BigIB;
CBigVB<CTerSurface::STerSurfVertex>         *CTerSurface::m_BigVB;
CBigVB<CTerSurface::STerSurfVertexM>        *CTerSurface::m_BigVBM;
CTerSurface                                 *CTerSurface::m_Surfaces;
int                                          CTerSurface::m_SurfacesCnt;

CTerSurface      **CTerSurface::m_SurfacesDraw;
int                CTerSurface::m_SurfacesDrawCount;
unsigned           CTerSurface::m_PreparePass;
bool               CTerSurface::m_DrawOrderSorted;


CTerSurface::CTerSurface(void):m_Flags(0),m_Tex(NULL),m_TexGloss(NULL)
{

//#ifdef _DEBUG
//    unstable = 0;
//#endif
}

CTerSurface::~CTerSurface()
{
    if (FLAG(m_Flags, SURFF_MACRO) && m_BigVBM)
    {
        if (m_BigVBM->DelSource(&m_VertsSourceM))
        {
            CBigVB<STerSurfVertexM>::DestroyBigVB(m_BigVBM);
            m_BigVBM = nullptr;
        }
        HFree(m_VertsSourceM.verts, g_MatrixHeap);
    }
    else if (!FLAG(m_Flags, SURFF_MACRO) && m_BigVB)
    {
        if (m_BigVB->DelSource(&m_VertsSource))
        {
            CBigVB<STerSurfVertex>::DestroyBigVB(m_BigVB);
            m_BigVB = nullptr;
        }
        HFree(m_VertsSource.verts, g_MatrixHeap);
    }
    if (m_BigIB)
    {
        if (m_BigIB->DelSource(&m_IdxsSource))
        {
            CBigIB::DestroyBigIB(m_BigIB);
            m_BigIB = NULL;
        }
        HFree(m_IdxsSource.inds, g_MatrixHeap);
    }

}

void CTerSurface::AllocSurfaces(int n)
{
    m_SurfacesCnt = n;
    if (n)
    {
        m_Surfaces = (CTerSurface *)HAlloc(sizeof(CTerSurface) * n, g_MatrixHeap);
        m_SurfacesDraw = (CTerSurface **)HAlloc(sizeof(CTerSurface *) * n, g_MatrixHeap);

    } else
    {
        m_Surfaces = NULL;
        m_SurfacesDraw = NULL;
        return;
    }

    for (int i=0; i<n; i++)
    {
        m_Surfaces[i].CTerSurface::CTerSurface();
    }


}


void CTerSurface::ClearSurfaces(void)
{
    for (int i=0; i<m_SurfacesCnt; i++)
    {
        m_Surfaces[i].~CTerSurface();
    }
    if (m_Surfaces) HFree(m_Surfaces, g_MatrixHeap);
    if (m_SurfacesDraw) HFree(m_SurfacesDraw, g_MatrixHeap);
}

//__forceinline bool InSurf(const D3DXVECTOR2 &p, const D3DXVECTOR2 *points)
//{
//    return PointLineCatch(points[0], points[1], p) &&
//           PointLineCatch(points[1], points[2], p) &&
//           PointLineCatch(points[2], points[3], p) &&
//           PointLineCatch(points[3], points[0], p);
//
//}


static CWStr ResolveTerrainAsset(const CWStr &name)
{
    const wchar *leaf = name.Get();
    for (const wchar *p = leaf; *p; ++p)
        if (*p == L'\\' || *p == L'/') leaf = p + 1;

    const wchar *ext = wcsrchr(leaf, L'.');
    if (ext && _wcsicmp(ext, L".dds") && _wcsicmp(ext, L".png") &&
        _wcsicmp(ext, L".bmp") && _wcsicmp(ext, L".jpg"))
        return name;

    CWStr key(L"Map.Terrain.", g_CacheHeap);
    if (ext) key.Add(leaf, int(ext - leaf));
    else key.Add(leaf);
    return BattleAsset(key, name);
}

void CTerSurface::Load(BYTE *raw)
{
    if (m_BigVB == NULL) m_BigVB = CBigVB<STerSurfVertex>::NewBigVB(g_MatrixHeap);

    int ids = *(int *)raw; raw += sizeof(int);

    m_Index = *(int *)raw; raw += sizeof(int);
    m_Color = *(DWORD *)raw; raw += sizeof(DWORD);

    CWStr name(g_CacheHeap);
    name = g_MatrixMap->IdsGet(ids).GetStrPar(0, L"?");

    m_Tex = (CTextureManaged *)g_Cache->Get(cc_TextureManaged, ResolveBattleTexture(ResolveTerrainAsset(name)).Get());

    int par = g_MatrixMap->IdsGet(ids).GetCountPar(L"?");
    if (par > 1)
    {
        CWStr parn(g_CacheHeap), park(g_CacheHeap), parv(g_CacheHeap);
        for (int i=1; i<par; ++i)
        {
            parn = g_MatrixMap->IdsGet(ids).GetStrPar(i,L"?");
            park = parn.GetStrPar(0,L"=");
            parv = parn.GetStrPar(1,L"=");

            if (g_Config.m_LandTexturesGloss && (PAR_TOP_TEX_GLOSS == park))
            {
                CWStr gloss_name(g_CacheHeap);
                CacheReplaceFileNameAndExt(gloss_name,name.Get(), parv.Get());
                if(!parv.IsEmpty() && CFile::FileExist(name,gloss_name.Get(),L"png~dds"))
                {
                    m_TexGloss = (CTextureManaged *)g_Cache->Get(cc_TextureManaged, gloss_name);
                    SETFLAG(m_Flags, SURFF_GLOSS);
                }

            }

        }

    }



    if (m_Color == 0xFFFFFFFF) SETFLAG(m_Flags, SURFF_WHITE);

    DWORD vcnt = *(DWORD *)raw; raw += sizeof(DWORD);
    DWORD idxsz = *(DWORD *)raw; raw += sizeof(DWORD);
    DWORD grpsc = *(DWORD *)raw; raw += sizeof(DWORD);

    m_DispX = *(float *)raw; raw += sizeof(float);
    m_DispY = *(float *)raw; raw += sizeof(float);

    m_VertsSource.size = sizeof(STerSurfVertex) * vcnt;
    m_VertsSource.verts = (STerSurfVertex *)HAlloc(m_VertsSource.size, g_MatrixHeap);
    for (DWORD i=0; i<vcnt; ++i)
    {
        m_VertsSource.verts[i].p.x = *(float *)raw; raw += sizeof(float);
        m_VertsSource.verts[i].p.y = *(float *)raw; raw += sizeof(float);
        m_VertsSource.verts[i].p.z = *(float *)raw; raw += sizeof(float);

        g_MatrixMap->GetNormal( &m_VertsSource.verts[i].n, m_VertsSource.verts[i].p.x, m_VertsSource.verts[i].p.y);

        m_VertsSource.verts[i].color = *(DWORD *)raw; raw += sizeof(DWORD);
        m_VertsSource.verts[i].tu = *(float *)raw; raw += sizeof(float);
        m_VertsSource.verts[i].tv = *(float *)raw; raw += sizeof(float);

        
        if (!FLAG(m_Flags, SURFF_WRAPY) && (m_VertsSource.verts[i].tv < 0 || m_VertsSource.verts[i].tv > 1)) SETFLAG(m_Flags, SURFF_WRAPY);
    }

    m_BigVB->AddSource(&m_VertsSource);

    m_IdxsSource.size = idxsz;
    m_IdxsSource.inds = (WORD *)HAlloc(idxsz, g_MatrixHeap);
    memcpy(m_IdxsSource.inds, raw, idxsz);
    raw += idxsz;

    if (m_BigIB == NULL) m_BigIB = CBigIB::NewBigIB(g_MatrixHeap);
    m_BigIB->AddSource(&m_IdxsSource);


    for (DWORD i=0; i<grpsc; ++i)
    {
        DWORD idx = *(DWORD *)raw; raw += sizeof(DWORD);
        CMatrixMapGroup *g = g_MatrixMap->GetGroupByIndex(idx);
        ASSERT(g != NULL);
        g->AddSurface(this);       
    }
}
void CTerSurface::LoadM(BYTE *raw)
{
    if (m_BigVBM == NULL) m_BigVBM = CBigVB<STerSurfVertexM>::NewBigVB(g_MatrixHeap);

    SETFLAG(m_Flags, SURFF_MACRO);

    int ids = *(int *)raw; raw += sizeof(int);

    m_Index = *(int *)raw; raw += sizeof(int);
    m_Color = *(DWORD *)raw; raw += sizeof(DWORD);

    CWStr name(g_CacheHeap);
    name = g_MatrixMap->IdsGet(ids).GetStrPar(0, L"?");

    m_Tex = (CTextureManaged *)g_Cache->Get(cc_TextureManaged, ResolveBattleTexture(ResolveTerrainAsset(name)).Get());

    int par = g_MatrixMap->IdsGet(ids).GetCountPar(L"?");
    if (par > 1)
    {
        CWStr parn(g_CacheHeap), park(g_CacheHeap), parv(g_CacheHeap);
        for (int i=1; i<par; ++i)
        {
            parn = g_MatrixMap->IdsGet(ids).GetStrPar(i,L"?");
            park = parn.GetStrPar(0,L"=");
            parv = parn.GetStrPar(1,L"=");

            if (g_Config.m_LandTexturesGloss && (PAR_TOP_TEX_GLOSS == park))
            {
                CWStr gloss_name(g_CacheHeap);
                CacheReplaceFileNameAndExt(gloss_name,name.Get(), parv.Get());
                if(CFile::FileExist(name,gloss_name.Get(),L"png~dds"))
                {
                    m_TexGloss = (CTextureManaged *)g_Cache->Get(cc_TextureManaged, gloss_name);
                    SETFLAG(m_Flags, SURFF_GLOSS);
                }

            }

        }

    }


    if (m_Color == 0xFFFFFFFF) SETFLAG(m_Flags, SURFF_WHITE);

    DWORD vcnt = *(DWORD *)raw; raw += sizeof(DWORD);
    DWORD idxsz = *(DWORD *)raw; raw += sizeof(DWORD);
    DWORD grpsc = *(DWORD *)raw; raw += sizeof(DWORD);

    m_DispX = *(float *)raw; raw += sizeof(float);
    m_DispY = *(float *)raw; raw += sizeof(float);

    m_VertsSourceM.size = sizeof(STerSurfVertexM) * vcnt;
    m_VertsSourceM.verts = (STerSurfVertexM *)HAlloc(m_VertsSourceM.size, g_MatrixHeap);
    for (DWORD i=0; i<vcnt; ++i)
    {
        m_VertsSourceM.verts[i].p.x = *(float *)raw; raw += sizeof(float);
        m_VertsSourceM.verts[i].p.y = *(float *)raw; raw += sizeof(float);
        m_VertsSourceM.verts[i].p.z = *(float *)raw; raw += sizeof(float);
        g_MatrixMap->GetNormal( &m_VertsSourceM.verts[i].n, m_VertsSourceM.verts[i].p.x, m_VertsSourceM.verts[i].p.y);
        m_VertsSourceM.verts[i].color = *(DWORD *)raw; raw += sizeof(DWORD);
        m_VertsSourceM.verts[i].tu = *(float *)raw; raw += sizeof(float);
        m_VertsSourceM.verts[i].tv = *(float *)raw; raw += sizeof(float);
        m_VertsSourceM.verts[i].tum = *(float *)raw; raw += sizeof(float);
        m_VertsSourceM.verts[i].tvm = *(float *)raw; raw += sizeof(float);

        if (!FLAG(m_Flags, SURFF_WRAPY) && (m_VertsSourceM.verts[i].tv < 0 || m_VertsSourceM.verts[i].tv > 1)) SETFLAG(m_Flags, SURFF_WRAPY);
    }

    m_BigVBM->AddSource(&m_VertsSourceM);

    m_IdxsSource.size = idxsz;
    m_IdxsSource.inds = (WORD *)HAlloc(idxsz, g_MatrixHeap);
    memcpy(m_IdxsSource.inds, raw, idxsz);
    raw += idxsz;

    if (m_BigIB == NULL) m_BigIB = CBigIB::NewBigIB(g_MatrixHeap);
    m_BigIB->AddSource(&m_IdxsSource);

    for (DWORD i=0; i<grpsc; ++i)
    {
        DWORD idx = *(DWORD *)raw; raw += sizeof(DWORD);
        CMatrixMapGroup *g = g_MatrixMap->GetGroupByIndex(idx);
        ASSERT(g != NULL);
        g->AddSurface(this);       
    }

}


void CTerSurface::BeforeDrawAll(void)
{
    if (++m_PreparePass == 0)
    {
        for (int i = 0; i < m_SurfacesCnt; ++i) m_Surfaces[i].m_PrepareMarker = 0;
        ++m_PreparePass;
    }
    m_SurfacesDrawCount = 0;
    m_DrawOrderSorted = true;
}

void CTerSurface::BeforeDraw(void)
{
    if (m_PrepareMarker == m_PreparePass) return;
    m_PrepareMarker = m_PreparePass;

    if (FLAG(m_Flags, SURFF_MACRO)) m_VertsSourceM.Prepare(m_BigVBM);
    else m_VertsSource.Prepare(m_BigVB);
    m_IdxsSource.Prepare(m_BigIB);
    m_Tex->Preload();
    if (m_TexGloss) m_TexGloss->Preload();

    if (m_SurfacesDrawCount && m_Index < m_SurfacesDraw[m_SurfacesDrawCount - 1]->m_Index)
        m_DrawOrderSorted = false;
    m_PrepareOrder = m_SurfacesDrawCount;
    m_SurfacesDraw[m_SurfacesDrawCount++] = this;
}

void CTerSurface::DrawAll(void)
{
    if (!m_SurfacesDrawCount || !m_BigIB) return;
    if (!m_DrawOrderSorted)
    {
        std::sort(m_SurfacesDraw, m_SurfacesDraw + m_SurfacesDrawCount,
            [](const CTerSurface *left, const CTerSurface *right)
            {
                if (left->m_Index != right->m_Index) return left->m_Index < right->m_Index;
                return left->m_PrepareOrder < right->m_PrepareOrder;
            });
        m_DrawOrderSorted = true;
    }

    g_D3DD->SetRenderState(D3DRS_ALPHABLENDENABLE, TRUE);
    g_D3DD->SetRenderState(D3DRS_ZWRITEENABLE, FALSE);

    int activeFormat = -1;
    m_BigIB->BeforeDraw();
    for (int i = 0; i < m_SurfacesDrawCount; ++i)
    {
#ifdef _DEBUG
        if (g_MatrixMap->m_KeyDown && g_MatrixMap->m_KeyScan == KEY_0) continue;
#endif
        CTerSurface *surface = m_SurfacesDraw[i];
        const bool macro = FLAG(surface->m_Flags, SURFF_MACRO);
        if (activeFormat != int(macro))
        {
            const HRESULT result = g_D3DD->SetFVF(macro ? STerSurfVertexM::FVF : STerSurfVertex::FVF);
            if (FAILED(result))
            {
                ReportRenderFailure(L"bind terrain decal vertex format", result);
                activeFormat = -1;
                continue;
            }

            // Each format has its own pool backed by the same device stream.
            if (macro) m_BigVBM->BeforeDraw();
            else m_BigVB->BeforeDraw();
            activeFormat = macro;
        }
        surface->Draw();
    }

    g_D3DD->SetRenderState( D3DRS_ALPHABLENDENABLE,   FALSE );
    g_D3DD->SetRenderState( D3DRS_ZWRITEENABLE, TRUE);


    g_D3DD->SetRenderState(D3DRS_FILLMODE, D3DFILL_SOLID);
}



void CTerSurface::Draw()
{
    if (!m_BigIB || m_IdxsSource.size < 3 * sizeof(WORD)) return;

    int vbase = -1;
    int vcnt;
    if (FLAG(m_Flags, SURFF_MACRO))
    {
        if (m_BigVBM)
        {
            vbase = m_VertsSourceM.Select(m_BigVBM);
            vcnt = m_VertsSourceM.size / sizeof(STerSurfVertexM);
        }
    } else
    {
        if (m_BigVB)
        {
            vbase = m_VertsSource.Select(m_BigVB);
            vcnt = m_VertsSource.size / sizeof(STerSurfVertex);
        }

    }

    if (vbase < 0) return;
    
    int ibase = m_IdxsSource.Select(m_BigIB);
    if (ibase < 0) return;

    D3DMATRIX m;
    m = g_MatrixMap->GetIdentityMatrix();
    m._41 = m_DispX;
    m._42 = m_DispY;

    HRESULT result = g_D3DD->SetTransform(D3DTS_WORLD, &m);
    if (SUCCEEDED(result)) result = g_D3DD->SetRenderState(D3DRS_TEXTUREFACTOR, m_Color);
    if (FAILED(result))
    {
        ReportRenderFailure(L"prepare terrain decal draw", result);
        return;
    }

    const int type = m_Flags & SURF_FLAG_MASK;
    for (int pass = 0; pass < g_Render->m_TerSurfPass[type]; ++pass)
    {
        g_Render->m_TerSurfTex[type](m_Tex, m_TexGloss, pass);
        g_Render->m_TerSurf[type](pass, FLAG(m_Flags, SURFF_WRAPY));
        result = RenderDrawDevice()->DrawIndexedPrimitive(D3DPT_TRIANGLESTRIP,
            vbase, 0, vcnt, ibase, m_IdxsSource.size / sizeof(WORD) - 2);
        if (FAILED(result))
        {
            ReportRenderFailure(L"draw terrain decal", result);
            break;
        }
    }
    g_Render->m_TerSurfClear[type]();
}

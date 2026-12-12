// navbridge: a tiled Recast/Detour navmesh from triangle soups, and the queries detour.py needs (ctypes).
// Offline tool only. Coordinates are Recast's: x (world Y), y up, z (world X). Polygon refs are 64-bit
// (RECASTNAVIGATION_DT_POLYREF64), so a whole continent fits in one mesh.
//
// A mesh file is a header (nb_header) and then tile records appended block by block (nb_build): each block's
// triangles build the mesh tiles in an index range, so a continent is built a few map tiles at a time.
//
// Areas: 0 not walkable, AREA_SWIM (1) a water surface, AREA_GROUND (63) walkable ground. A swum yard costs
// SWIM_COST in path queries.

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <thread>
#include <unordered_set>
#include <vector>

#include "DetourNavMesh.h"
#include "DetourNavMeshBuilder.h"
#include "DetourNavMeshQuery.h"
#include "DetourCommon.h"
#include "Recast.h"

#define API extern "C" __declspec(dllexport)

static const unsigned char AREA_SWIM = 1;
static const unsigned char AREA_GROUND = RC_WALKABLE_AREA;
static const unsigned short FLAG_WALK = 1, FLAG_SWIM = 2;
static const float SWIM_COST = 1.5f;
static const int MAGIC = 'NAVB', VERSION = 2;

struct Params {           // the order detour.py passes them in
    float cs, ch, slope, height, climb, radius;
    float tileSize, maxEdgeLen, maxError, minRegion, mergeRegion, detailDist, detailError;
};

struct TileOut { unsigned char* data; int size; };

static bool buildTile(const float* tris, const unsigned char* areas, const std::vector<int>& ids, const Params& p,
                      const float* orig, int tx, int ty, TileOut& out, rcContext& ctx)
{
    out.data = nullptr;
    out.size = 0;
    if (ids.empty()) return true;
    rcConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.cs = p.cs;
    cfg.ch = p.ch;
    cfg.walkableSlopeAngle = p.slope;
    cfg.walkableHeight = (int)ceilf(p.height / p.ch);
    cfg.walkableClimb = (int)floorf(p.climb / p.ch);
    cfg.walkableRadius = (int)ceilf(p.radius / p.cs);
    cfg.maxEdgeLen = (int)(p.maxEdgeLen / p.cs);
    cfg.maxSimplificationError = p.maxError;
    cfg.minRegionArea = (int)(p.minRegion * p.minRegion);
    cfg.mergeRegionArea = (int)(p.mergeRegion * p.mergeRegion);
    cfg.maxVertsPerPoly = 6;
    cfg.tileSize = (int)p.tileSize;
    cfg.borderSize = cfg.walkableRadius + 3;
    cfg.width = cfg.tileSize + cfg.borderSize * 2;
    cfg.height = cfg.tileSize + cfg.borderSize * 2;
    cfg.detailSampleDist = p.detailDist;
    cfg.detailSampleMaxError = p.detailError;
    const float tw = cfg.tileSize * cfg.cs;
    float y0 = 1e30f, y1 = -1e30f;
    std::vector<float> v(ids.size() * 9);
    std::vector<unsigned char> a(ids.size());
    for (size_t i = 0; i < ids.size(); i++) {
        memcpy(&v[i * 9], tris + (size_t)ids[i] * 9, 9 * sizeof(float));
        a[i] = areas[ids[i]];
        for (int k = 0; k < 3; k++) { y0 = std::min(y0, v[i * 9 + k * 3 + 1]); y1 = std::max(y1, v[i * 9 + k * 3 + 1]); }
    }
    cfg.bmin[0] = orig[0] + tx * tw - cfg.borderSize * cfg.cs;
    cfg.bmin[1] = y0 - 1;
    cfg.bmin[2] = orig[2] + ty * tw - cfg.borderSize * cfg.cs;
    cfg.bmax[0] = orig[0] + (tx + 1) * tw + cfg.borderSize * cfg.cs;
    cfg.bmax[1] = y1 + p.height + 1;
    cfg.bmax[2] = orig[2] + (ty + 1) * tw + cfg.borderSize * cfg.cs;

    rcHeightfield* hf = rcAllocHeightfield();
    if (!rcCreateHeightfield(&ctx, *hf, cfg.width, cfg.height, cfg.bmin, cfg.bmax, cfg.cs, cfg.ch)) {
        rcFreeHeightField(hf);
        return false;
    }
    rcRasterizeTriangles(&ctx, v.data(), a.data(), (int)ids.size(), *hf, cfg.walkableClimb);
    rcFilterLowHangingWalkableObstacles(&ctx, cfg.walkableClimb, *hf);
    rcFilterLedgeSpans(&ctx, cfg.walkableHeight, cfg.walkableClimb, *hf);
    rcFilterWalkableLowHeightSpans(&ctx, cfg.walkableHeight, *hf);
    rcCompactHeightfield* chf = rcAllocCompactHeightfield();
    bool ok = rcBuildCompactHeightfield(&ctx, cfg.walkableHeight, cfg.walkableClimb, *hf, *chf);
    rcFreeHeightField(hf);
    if (!ok) { rcFreeCompactHeightfield(chf); return false; }
    rcErodeWalkableArea(&ctx, cfg.walkableRadius, *chf);
    rcBuildDistanceField(&ctx, *chf);
    rcBuildRegions(&ctx, *chf, cfg.borderSize, cfg.minRegionArea, cfg.mergeRegionArea);
    rcContourSet* cset = rcAllocContourSet();
    rcBuildContours(&ctx, *chf, cfg.maxSimplificationError, cfg.maxEdgeLen, *cset);
    rcPolyMesh* pm = rcAllocPolyMesh();
    rcPolyMeshDetail* dm = rcAllocPolyMeshDetail();
    ok = rcBuildPolyMesh(&ctx, *cset, cfg.maxVertsPerPoly, *pm) &&
         rcBuildPolyMeshDetail(&ctx, *pm, *chf, cfg.detailSampleDist, cfg.detailSampleMaxError, *dm);
    rcFreeContourSet(cset);
    rcFreeCompactHeightfield(chf);
    if (ok && pm->npolys > 0) {
        for (int i = 0; i < pm->npolys; i++)
            pm->flags[i] = pm->areas[i] == AREA_SWIM ? FLAG_SWIM : FLAG_WALK;
        dtNavMeshCreateParams np;
        memset(&np, 0, sizeof(np));
        np.verts = pm->verts; np.vertCount = pm->nverts;
        np.polys = pm->polys; np.polyAreas = pm->areas; np.polyFlags = pm->flags;
        np.polyCount = pm->npolys; np.nvp = pm->nvp;
        np.detailMeshes = dm->meshes; np.detailVerts = dm->verts; np.detailVertsCount = dm->nverts;
        np.detailTris = dm->tris; np.detailTriCount = dm->ntris;
        np.walkableHeight = p.height; np.walkableRadius = p.radius; np.walkableClimb = p.climb;
        np.tileX = tx; np.tileY = ty; np.tileLayer = 0;
        rcVcopy(np.bmin, pm->bmin); rcVcopy(np.bmax, pm->bmax);
        np.cs = cfg.cs; np.ch = cfg.ch; np.buildBvTree = true;
        if (!dtCreateNavMeshData(&np, &out.data, &out.size)) { out.data = nullptr; out.size = 0; }
    }
    rcFreePolyMesh(pm);
    rcFreePolyMeshDetail(dm);
    return ok;
}

// Starts a mesh file: orig (x, y, z) is tile (0, 0)'s corner, tiles tw wide.
API int nb_header(const char* path, const float* orig, float tw)
{
    dtNavMeshParams nmp;
    memset(&nmp, 0, sizeof(nmp));
    rcVcopy(nmp.orig, orig);
    nmp.tileWidth = tw;
    nmp.tileHeight = tw;
    nmp.maxTiles = 1 << 18;
    nmp.maxPolys = 1 << 16;
    FILE* f = fopen(path, "wb");
    if (!f) return 0;
    fwrite(&MAGIC, 4, 1, f);
    fwrite(&VERSION, 4, 1, f);
    fwrite(&nmp, sizeof(nmp), 1, f);
    fclose(f);
    return 1;
}

// Builds the mesh tiles x in [tx0, tx1], z in [ty0, ty1] from nt triangles (9 floats each) and appends them to the
// file nb_header started. Returns the number of tiles with polygons, or -1 - failures.
API int nb_build(const float* tris, const unsigned char* areas, int nt, const float* params, const float* orig,
                 int tx0, int tx1, int ty0, int ty1, const char* path, int threads)
{
    Params p;
    memcpy(&p, params, sizeof(p));
    const float tw = p.tileSize * p.cs;
    const int TX = tx1 - tx0 + 1, TY = ty1 - ty0 + 1;
    const float border = (ceilf(p.radius / p.cs) + 3) * p.cs;
    std::vector<std::vector<int>> bins((size_t)TX * TY);
    for (int i = 0; i < nt; i++) {
        const float* t = tris + (size_t)i * 9;
        float x0 = std::min(t[0], std::min(t[3], t[6])), x1 = std::max(t[0], std::max(t[3], t[6]));
        float z0 = std::min(t[2], std::min(t[5], t[8])), z1 = std::max(t[2], std::max(t[5], t[8]));
        int a0 = std::max(tx0, (int)floorf((x0 - border - orig[0]) / tw));
        int a1 = std::min(tx1, (int)floorf((x1 + border - orig[0]) / tw));
        int b0 = std::max(ty0, (int)floorf((z0 - border - orig[2]) / tw));
        int b1 = std::min(ty1, (int)floorf((z1 + border - orig[2]) / tw));
        for (int b = b0; b <= b1; b++)
            for (int a = a0; a <= a1; a++) bins[(size_t)(b - ty0) * TX + (a - tx0)].push_back(i);
    }
    std::vector<TileOut> outs((size_t)TX * TY);
    std::atomic<int> next(0), failed(0);
    auto work = [&]() {
        rcContext ctx(false);
        for (;;) {
            int i = next++;
            if (i >= TX * TY) break;
            if (!buildTile(tris, areas, bins[i], p, orig, tx0 + i % TX, ty0 + i / TX, outs[i], ctx)) failed++;
        }
    };
    std::vector<std::thread> pool;
    for (int k = 0; k < std::max(1, threads); k++) pool.emplace_back(work);
    for (auto& t : pool) t.join();
    FILE* f = fopen(path, "ab");
    if (!f) return -1;
    int n = 0;
    for (auto& o : outs) {
        if (!o.data) continue;
        fwrite(&o.size, 4, 1, f);
        fwrite(o.data, 1, o.size, f);
        dtFree(o.data);
        n++;
    }
    fclose(f);
    return failed ? -1 - failed.load() : n;
}

struct Handle {
    dtNavMesh* mesh;
    dtNavMeshQuery* query;
    dtQueryFilter filter;
    std::unordered_set<dtPolyRef> reach;
};

API void* nb_open(const char* path)
{
    FILE* f = fopen(path, "rb");
    if (!f) return nullptr;
    int magic, version;
    dtNavMeshParams nmp;
    if (fread(&magic, 4, 1, f) != 1 || magic != MAGIC || fread(&version, 4, 1, f) != 1 || version != VERSION ||
        fread(&nmp, sizeof(nmp), 1, f) != 1) { fclose(f); return nullptr; }
    Handle* h = new Handle();
    h->mesh = dtAllocNavMesh();
    h->mesh->init(&nmp);
    int size;
    while (fread(&size, 4, 1, f) == 1) {
        unsigned char* data = (unsigned char*)dtAlloc(size, DT_ALLOC_PERM);
        if (fread(data, 1, size, f) != (size_t)size) { dtFree(data); break; }
        if (dtStatusFailed(h->mesh->addTile(data, size, DT_TILE_FREE_DATA, 0, nullptr))) dtFree(data);
    }
    fclose(f);
    h->query = dtAllocNavMeshQuery();
    h->query->init(h->mesh, 65535);
    h->filter.setIncludeFlags(FLAG_WALK | FLAG_SWIM);
    h->filter.setAreaCost(AREA_GROUND, 1.0f);
    h->filter.setAreaCost(AREA_SWIM, SWIM_COST);
    return h;
}

API void nb_close(void* hp)
{
    Handle* h = (Handle*)hp;
    if (!h) return;
    dtFreeNavMeshQuery(h->query);
    dtFreeNavMesh(h->mesh);
    delete h;
}

// Nearest polygon point to p within ext (half extents): writes it to out, returns 1, or 0 for none.
API int nb_nearest(void* hp, const float* p, const float* ext, float* out, unsigned long long* ref)
{
    Handle* h = (Handle*)hp;
    dtPolyRef r = 0;
    if (dtStatusFailed(h->query->findNearestPoly(p, ext, &h->filter, &r, out)) || !r) return 0;
    if (ref) *ref = (unsigned long long)r;
    return 1;
}

// A polygon's area (AREA_SWIM, AREA_GROUND), or -1.
API int nb_area(void* hp, unsigned long long ref)
{
    unsigned char area = 0;
    if (dtStatusFailed(((Handle*)hp)->mesh->getPolyArea((dtPolyRef)ref, &area))) return -1;
    return area;
}

// A path between two points (each snapped within ext): its corners to out (max maxPts, xyz), and stats[0] its length
// in the ground plane, stats[1] the yards of it swum, stats[2] 1 when the search reached the end (0: the corridor
// stops short of it, the nearest it gets). Returns the corner count, or 0 for no path.
API int nb_path(void* hp, const float* s, const float* e, const float* ext, float* out, int maxPts, float* stats)
{
    Handle* h = (Handle*)hp;
    dtPolyRef a = 0, b = 0;
    float sp[3], ep[3];
    if (dtStatusFailed(h->query->findNearestPoly(s, ext, &h->filter, &a, sp)) || !a) return 0;
    if (dtStatusFailed(h->query->findNearestPoly(e, ext, &h->filter, &b, ep)) || !b) return 0;
    static thread_local std::vector<dtPolyRef> corridor(8192);
    int n = 0;
    dtStatus st = h->query->findPath(a, b, sp, ep, &h->filter, corridor.data(), &n, (int)corridor.size());
    if (dtStatusFailed(st) || n == 0) return 0;
    stats[2] = corridor[n - 1] == b ? 1.0f : 0.0f;
    std::vector<unsigned char> flags(maxPts);
    std::vector<dtPolyRef> refs(maxPts);
    int m = 0;
    h->query->findStraightPath(sp, ep, corridor.data(), n, out, flags.data(), refs.data(), &m, maxPts);
    float len = 0, swim = 0;
    for (int i = 0; i + 1 < m; i++) {
        float dx = out[(i + 1) * 3] - out[i * 3], dz = out[(i + 1) * 3 + 2] - out[i * 3 + 2];
        float d = sqrtf(dx * dx + dz * dz);
        len += d;
        unsigned char area = 0;
        if (refs[i]) h->mesh->getPolyArea(refs[i], &area);
        if (area == AREA_SWIM) swim += d;
    }
    stats[0] = len;
    stats[1] = swim;
    return m;
}

// ---------------------------------------------------------------- export: every polygon, for graph.py
// Writes the whole mesh as a polygon graph to path (little-endian, columnar so numpy reads it in one go):
//   int32 magic 'NBGX', version 1, P polygons, V vertices, K links
//   int32 vstart[P + 1]   polygon i's vertices are verts[vstart[i] .. vstart[i + 1])
//   float verts[V * 3]    Recast axes (x = world Y, y up, z = world X)
//   uint8 area[P]         AREA_GROUND or AREA_SWIM
//   int32 lstart[P + 1]   polygon i's links are links[lstart[i] .. lstart[i + 1])
//   int32 nb[K]; uint8 edge[K], bmin[K], bmax[K]
// A link is Detour's own: the neighbour polygon (a global index: tiles in mesh order, polygons in tile order) over
// polygon edge `edge` (vertex edge .. edge + 1). Inside a tile it spans the whole edge (bmin 0, bmax 255); over a tile
// border an edge can link to several polygons, each over the part of it bmin/255 .. bmax/255. Off-mesh connections
// (none are built) are left out. Returns P, or -1.
API int nb_export(void* hp, const char* path)
{
    Handle* h = (Handle*)hp;
    const dtNavMesh* mesh = h->mesh;
    const int T = mesh->getMaxTiles();
    std::vector<int> base(T + 1, 0);
    for (int t = 0; t < T; t++) {
        const dtMeshTile* tile = mesh->getTile(t);
        base[t + 1] = base[t] + (tile && tile->header ? tile->header->polyCount : 0);
    }
    const int P = base[T];
    std::vector<int> vstart, lstart, nb;
    std::vector<float> verts;
    std::vector<unsigned char> area, edge, bmin, bmax;
    vstart.reserve(P + 1); lstart.reserve(P + 1); area.reserve(P);
    vstart.push_back(0); lstart.push_back(0);
    for (int t = 0; t < T; t++) {
        const dtMeshTile* tile = mesh->getTile(t);
        if (!tile || !tile->header) continue;
        for (int j = 0; j < tile->header->polyCount; j++) {
            const dtPoly& poly = tile->polys[j];
            if (poly.getType() == DT_POLYTYPE_OFFMESH_CONNECTION) {
                vstart.push_back((int)(verts.size() / 3)); lstart.push_back((int)nb.size()); area.push_back(0);
                continue;
            }
            for (int k = 0; k < poly.vertCount; k++) {
                const float* v = &tile->verts[poly.verts[k] * 3];
                verts.push_back(v[0]); verts.push_back(v[1]); verts.push_back(v[2]);
            }
            for (unsigned int k = poly.firstLink; k != DT_NULL_LINK; k = tile->links[k].next) {
                const dtLink& l = tile->links[k];
                if (!l.ref || l.edge >= poly.vertCount) continue;
                unsigned int salt, it, ip;
                mesh->decodePolyId(l.ref, salt, it, ip);
                nb.push_back(base[it] + (int)ip);
                edge.push_back(l.edge); bmin.push_back(l.bmin); bmax.push_back(l.bmax);
            }
            vstart.push_back((int)(verts.size() / 3));
            lstart.push_back((int)nb.size());
            area.push_back(poly.getArea());
        }
    }
    FILE* f = fopen(path, "wb");
    if (!f) return -1;
    const int head[5] = {'NBGX', 1, P, (int)(verts.size() / 3), (int)nb.size()};
    fwrite(head, 4, 5, f);
    fwrite(vstart.data(), 4, vstart.size(), f);
    fwrite(verts.data(), 4, verts.size(), f);
    fwrite(area.data(), 1, area.size(), f);
    fwrite(lstart.data(), 4, lstart.size(), f);
    fwrite(nb.data(), 4, nb.size(), f);
    fwrite(edge.data(), 1, edge.size(), f);
    fwrite(bmin.data(), 1, bmin.size(), f);
    fwrite(bmax.data(), 1, bmax.size(), f);
    fclose(f);
    return P;
}

// ---------------------------------------------------------------- coverage: which ground squares the main mesh covers
// Marks every polygon reachable (by links) from the ones nearest the n seeds (xyz, each within ext). Returns how many.
API int nb_flood(void* hp, const float* seeds, int n, const float* ext)
{
    Handle* h = (Handle*)hp;
    h->reach.clear();
    std::vector<dtPolyRef> stack;
    for (int i = 0; i < n; i++) {
        dtPolyRef start = 0;
        float np_[3];
        if (dtStatusFailed(h->query->findNearestPoly(seeds + i * 3, ext, &h->filter, &start, np_)) || !start) continue;
        if (h->reach.insert(start).second) stack.push_back(start);
    }
    while (!stack.empty()) {
        dtPolyRef r = stack.back();
        stack.pop_back();
        const dtMeshTile* tile = nullptr;
        const dtPoly* poly = nullptr;
        h->mesh->getTileAndPolyByRefUnsafe(r, &tile, &poly);
        for (unsigned int k = poly->firstLink; k != DT_NULL_LINK; k = tile->links[k].next) {
            dtPolyRef nb = tile->links[k].ref;
            if (nb && h->reach.insert(nb).second) stack.push_back(nb);
        }
    }
    return (int)h->reach.size();
}

// For n square centres (x, z: Recast axes; half: half the square's side), out[i]: 0 nothing walkable over the
// square, 1 reached ground, 2 reached swim only, 3 only unreached polygons (a roof, a walled-off piece).
// hts (optional, 4 per square, half yards, -32768 none): the reached ground's lowest and highest height straight
// over the square's centre, then the lowest and highest of the reached ground touching the square anywhere.
API void nb_cover(void* hp, const float* xz, int n, float half, float y0, float y1, unsigned char* out, short* hts)
{
    Handle* h = (Handle*)hp;
    const float ext[3] = {half, (y1 - y0) / 2, half};
    dtPolyRef polys[256];
    for (int i = 0; i < n; i++) {
        const float c[3] = {xz[i * 2], (y0 + y1) / 2, xz[i * 2 + 1]};
        int m = 0;
        h->query->queryPolygons(c, ext, &h->filter, polys, &m, 256);
        unsigned char best = 0;
        float cmin = 1e9f, cmax = -1e9f, tmin = 1e9f, tmax = -1e9f;
        for (int k = 0; k < m; k++) {
            if (!hts && best == 1) break;
            float cp[3];
            bool over = false;
            if (dtStatusFailed(h->query->closestPointOnPoly(polys[k], c, cp, &over))) continue;
            if (fabsf(cp[0] - c[0]) > half || fabsf(cp[2] - c[2]) > half) continue;     // poly misses the square
            if (!h->reach.count(polys[k])) { if (!best) best = 3; continue; }
            unsigned char area = 0;
            h->mesh->getPolyArea(polys[k], &area);
            best = area == AREA_SWIM ? (best == 0 || best == 3 ? 2 : best) : 1;
            if (area == AREA_SWIM) continue;
            tmin = fminf(tmin, cp[1]); tmax = fmaxf(tmax, cp[1]);
            float hy;
            if (over && dtStatusSucceed(h->query->getPolyHeight(polys[k], c, &hy))) { cmin = fminf(cmin, hy); cmax = fmaxf(cmax, hy); }
        }
        out[i] = best;
        if (hts) {
            short* o = hts + i * 4;
            o[0] = cmin < 1e8f ? (short)lrintf(cmin * 2) : -32768;
            o[1] = cmax > -1e8f ? (short)lrintf(cmax * 2) : -32768;
            o[2] = tmin < 1e8f ? (short)lrintf(tmin * 2) : -32768;
            o[3] = tmax > -1e8f ? (short)lrintf(tmax * 2) : -32768;
        }
    }
}

// Which open quads a step on the mesh can't cross (out[i] = 1: block it). A quad is open when reached ground touches
// it, so the ground at a cliff's top and at its foot left neighbouring quads open, and a route stepped down the cliff
// between them, or slipped through gaps in a canyon's edge (Durotar, Redridge, 2026-12-11). The grid: quad (r, c) is
// centred at recast (x0 - c * step, z0 - r * step); ch the lowest reached ground straight over each centre (half
// yards, -32768 none); cover nb_cover's codes (1, 2 open).
// Only between ground more than `rise` yd apart, and steeper than 0.8 yd a yard (with the 3-quad reach, any hillside
// with a tree on it counted: 912 -> 1029 flagged): tested everywhere, every tree and fence blocked the quads round it,
// and routes lost their ways (eight zones: 912 -> 1304 flagged, "we have no way" 139 -> 527).
//  - Two side-by-side quads with ground over their centres: blocked both if the mesh can't walk straight between.
//  - A quad without (a cliff face, a wall): blocked if the nearest such quads on either side of it, along any of four
//    lines within 3 quads, can't be walked between.
static bool centrePoly(dtNavMeshQuery* q, const Handle* h, float x, float y, float z, dtPolyRef* ref)
{
    const float c[3] = {x, y, z}, ext[3] = {0.1f, 1.5f, 0.1f};
    dtPolyRef polys[32];
    int m = 0;
    q->queryPolygons(c, ext, &h->filter, polys, &m, 32);
    for (int k = 0; k < m; k++) {
        if (!h->reach.count(polys[k])) continue;
        float hy;
        if (dtStatusSucceed(q->getPolyHeight(polys[k], c, &hy)) && fabsf(hy - y) < 1.0f) { *ref = polys[k]; return true; }
    }
    return false;
}

API void nb_steps(void* hp, int H, int W, float x0, float z0, float step, const short* ch, const unsigned char* cover,
                  unsigned char* out, int threads, float rise)
{
    Handle* h = (Handle*)hp;
    const short NONE = -32768;
    auto open = [&](long i) { return cover[i] == 1 || cover[i] == 2; };
    auto has = [&](long i) { return ch[i] != NONE && cover[i] == 1; };
    std::atomic<int> nextRow(0);
    auto work = [&]() {
        dtNavMeshQuery* q = dtAllocNavMeshQuery();
        q->init(h->mesh, 1024);
        dtPolyRef path[64];
        float hitN[3];
        auto walk = [&](int r1, int c1, int r2, int c2) -> bool {      // true: the mesh walks straight between centres
            long i1 = (long)r1 * W + c1, i2 = (long)r2 * W + c2;
            float dist = step * sqrtf((float)((r2 - r1) * (r2 - r1) + (c2 - c1) * (c2 - c1)));
            if (abs(ch[i1] - ch[i2]) * 0.5f <= std::max(rise, 0.8f * dist)) return true;   // a slope, a tree, a wall: not a cliff
            float a[3] = {x0 - c1 * step, ch[i1] * 0.5f, z0 - r1 * step};
            float b[3] = {x0 - c2 * step, ch[i2] * 0.5f, z0 - r2 * step};
            dtPolyRef ra;
            if (!centrePoly(q, h, a[0], a[1], a[2], &ra)) return true;   // can't tell: leave it to the cover
            float t = 0;
            int n = 0;
            if (dtStatusFailed(q->raycast(ra, a, b, &h->filter, &t, hitN, path, &n, 64))) return true;
            if (t >= 1.0f) {
                float hy;
                if (!(dtStatusSucceed(q->getPolyHeight(path[n - 1], b, &hy)) && fabsf(hy - b[1]) > 3.0f)) return true;
            }
            // Not straight (a tree, a rock, another level): a short way round still counts as a step.
            dtPolyRef rb;
            if (!centrePoly(q, h, b[0], b[1], b[2], &rb)) return true;
            if (dtStatusFailed(q->findPath(ra, rb, a, b, &h->filter, path, &n, 64)) || n == 0 || path[n - 1] != rb) return false;
            float sp[3 * 16];
            int ns = 0;
            if (dtStatusFailed(q->findStraightPath(a, b, path, n, sp, nullptr, nullptr, &ns, 16))) return false;
            float len = 0;
            for (int k = 1; k < ns; k++) len += dtVdist(sp + 3 * (k - 1), sp + 3 * k);
            return ns > 0 && len <= 2.5f * dist + 4.0f;
        };
        static const int D[4][2] = {{0, 1}, {1, 0}, {1, 1}, {1, -1}};
        for (int r = nextRow++; r < H; r = nextRow++) {
            for (int c = 0; c < W; c++) {
                long i = (long)r * W + c;
                if (!open(i)) continue;
                if (has(i)) {
                    for (auto& d : D) {
                        int r2 = r + d[0], c2 = c + d[1];
                        if (r2 < 0 || r2 >= H || c2 < 0 || c2 >= W) continue;
                        long j = (long)r2 * W + c2;
                        if (has(j) && !walk(r, c, r2, c2)) { out[i] = 1; out[j] = 1; }
                    }
                } else {
                    for (auto& d : D) {
                        int ra = -1, ca = -1, rb = -1, cb = -1;
                        for (int s = 1; s <= 3 && ra < 0; s++) {
                            int rr = r - d[0] * s, cc = c - d[1] * s;
                            if (rr < 0 || rr >= H || cc < 0 || cc >= W) break;
                            if (has((long)rr * W + cc)) { ra = rr; ca = cc; }
                        }
                        for (int s = 1; s <= 3 && rb < 0; s++) {
                            int rr = r + d[0] * s, cc = c + d[1] * s;
                            if (rr < 0 || rr >= H || cc < 0 || cc >= W) break;
                            if (has((long)rr * W + cc)) { rb = rr; cb = cc; }
                        }
                        if (ra >= 0 && rb >= 0 && !walk(ra, ca, rb, cb)) { out[i] = 1; break; }
                    }
                }
            }
        }
        dtFreeNavMeshQuery(q);
    };
    std::vector<std::thread> pool;
    for (int k = 0; k < std::max(1, threads); k++) pool.emplace_back(work);
    for (auto& t : pool) t.join();
}

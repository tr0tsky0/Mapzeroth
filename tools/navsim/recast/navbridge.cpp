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
#include <queue>
#include <unordered_map>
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
    std::vector<int> base;              // nb_index: tile t's first global polygon index (nb_export's numbering)
    std::vector<unsigned char> cls;     // nb_set_class: a class code (0..15) per global polygon index
    std::vector<float> up;              // nb_set_up: the way uphill (Recast x, z; a unit vector) of each rough polygon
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

// ================================================================ Stage 2: queries by global polygon index
// Global polygon indices are nb_export's: tiles in mesh order, polygons in tile order (graph.py's numbering).

static dtPolyRef refOf(Handle* h, int gi)
{
    int t = (int)(std::upper_bound(h->base.begin(), h->base.end(), gi) - h->base.begin()) - 1;
    const dtMeshTile* tile = ((const dtNavMesh*)h->mesh)->getTile(t);
    return h->mesh->getPolyRefBase(tile) | (dtPolyRef)(gi - h->base[t]);
}

static int giOf(Handle* h, dtPolyRef r)
{
    unsigned int salt, it, ip;
    h->mesh->decodePolyId(r, salt, it, ip);
    return h->base[it] + (int)ip;
}

static dtNavMeshQuery* newQuery(Handle* h, int nodes)
{
    dtNavMeshQuery* q = dtAllocNavMeshQuery();
    q->init(h->mesh, nodes);
    return q;
}

template <class F> static void parallel(int n, int threads, F f)
{
    std::atomic<int> next(0);
    std::vector<std::thread> pool;
    for (int k = 0; k < std::max(1, threads); k++)
        pool.emplace_back([&, k]() { for (int i = next++; i < n; i = next++) f(i, k); });
    for (auto& t : pool) t.join();
}

// Sets up the global numbering; returns the polygon count.
API int nb_index(void* hp)
{
    Handle* h = (Handle*)hp;
    const dtNavMesh* mesh = h->mesh;
    const int T = mesh->getMaxTiles();
    h->base.assign(T + 1, 0);
    for (int t = 0; t < T; t++) {
        const dtMeshTile* tile = mesh->getTile(t);
        h->base[t + 1] = h->base[t] + (tile && tile->header ? tile->header->polyCount : 0);
    }
    return h->base[T];
}

// Takes polygons out of every later query (their flags to 0: the filter includes none).
API void nb_exclude(void* hp, const int* polys, int n)
{
    Handle* h = (Handle*)hp;
    for (int i = 0; i < n; i++) h->mesh->setPolyFlags(refOf(h, polys[i]), 0);
}

// A class code (0..15) per polygon, for nb_raycast's per-class lengths.
API void nb_set_class(void* hp, const unsigned char* cls, int P)
{
    Handle* h = (Handle*)hp;
    h->cls.assign(cls, cls + P);
}

// The way uphill (Recast x, z; a unit vector, 0 0 where the ground isn't rough) per polygon (roughpack.py). With it set,
// class 15 of every class-yards row counts the uphill yards: each rough polygon's yards times the cosine between the
// leg and the way uphill, nothing for a leg along the slope or down it. They come on top of the polygon's own class
// (no polygon may be of class 15 itself). P 0 takes it off.
API void nb_set_up(void* hp, const float* up, int P)
{
    Handle* h = (Handle*)hp;
    h->up.assign(up, up + (size_t)P * 2);
}

// The uphill share of a leg a-b over polygon gi.
static inline float upShare(const Handle* h, int gi, const float* a, const float* b)
{
    if (h->up.empty()) return 0.0f;
    const float dx = b[0] - a[0], dz = b[2] - a[2];
    const float l = sqrtf(dx * dx + dz * dz);
    if (l < 1e-6f) return 0.0f;
    return std::max(0.0f, (dx * h->up[(size_t)gi * 2] + dz * h->up[(size_t)gi * 2 + 1]) / l);
}

// The part [t0, t1] of segment a-b (xz) inside convex polygon poly (Cyrus-Beck); false if it misses.
static bool clipSeg(const float* a, const float* b, const float* verts, int nv, float& t0, float& t1)
{
    t0 = 0; t1 = 1;
    float dx = b[0] - a[0], dz = b[2] - a[2];
    // Detour polygons wind clockwise seen from above in Recast's axes: find the inside side from the area's sign.
    float area = 0;
    for (int i = 0, j = nv - 1; i < nv; j = i++) area += verts[j * 3] * verts[i * 3 + 2] - verts[i * 3] * verts[j * 3 + 2];
    const float s = area > 0 ? 1.0f : -1.0f;
    for (int i = 0, j = nv - 1; i < nv; j = i++) {
        const float* p = verts + j * 3;
        const float* q = verts + i * 3;
        float ex = q[0] - p[0], ez = q[2] - p[2];
        // inside: s * cross(e, x - p) >= 0
        float num = s * (ex * (a[2] - p[2]) - ez * (a[0] - p[0]));
        float den = s * (ex * dz - ez * dx);
        if (fabsf(den) < 1e-9f) { if (num < -1e-4f) return false; continue; }
        float t = -num / den;
        if (den > 0) t0 = std::max(t0, t); else t1 = std::min(t1, t);
        if (t0 > t1 + 1e-6f) return false;
    }
    return true;
}

// n rays: from point s (Recast xyz) on polygon sp to point e, expected on polygon ep (-1: anywhere).
// out[i * 17]: 1 when the ray reaches e on ep without leaving the mesh, else 0; out[i * 17 + 1 + c]: the yards of it
// over polygons of class c (nb_set_class; all class 0 without it), 3D, split by each polygon's share of it.
API void nb_raycast(void* hp, int n, const int* sp, const float* s, const int* ep, const float* e, float* out,
                    int threads, int maxPath)
{
    Handle* h = (Handle*)hp;
    std::vector<dtNavMeshQuery*> qs(std::max(1, threads));
    for (auto& q : qs) q = newQuery(h, 256);
    parallel(n, threads, [&](int i, int k) {
        dtNavMeshQuery* q = qs[k];
        std::vector<dtPolyRef> path(maxPath);
        float* o = out + (size_t)i * 17;
        memset(o, 0, 17 * sizeof(float));
        const float* a = s + i * 3;
        const float* b = e + i * 3;
        float t = 0, nrm[3];
        int np = 0;
        dtPolyRef start = refOf(h, sp[i]);
        if (dtStatusFailed(q->raycast(start, a, b, &h->filter, &t, nrm, path.data(), &np, maxPath)) || np == 0) return;
        if (t < 1.0f || np >= maxPath) return;
        if (ep[i] >= 0 && path[np - 1] != refOf(h, ep[i])) return;
        o[0] = 1;
        const float L = dtVdist(a, b);
        for (int m = 0; m < np; m++) {
            const dtMeshTile* tile; const dtPoly* poly;
            h->mesh->getTileAndPolyByRefUnsafe(path[m], &tile, &poly);
            float vv[DT_VERTS_PER_POLYGON * 3];
            for (int v = 0; v < poly->vertCount; v++) dtVcopy(vv + v * 3, &tile->verts[poly->verts[v] * 3]);
            float t0, t1;
            if (!clipSeg(a, b, vv, poly->vertCount, t0, t1)) continue;
            int c = h->cls.empty() ? 0 : h->cls[giOf(h, path[m])];
            o[1 + (c & 15)] += (t1 - t0) * L;
            o[1 + 15] += (t1 - t0) * L * upShare(h, giOf(h, path[m]), a, b);
        }
    });
    for (auto q : qs) dtFreeNavMeshQuery(q);
}

// As nb_raycast, also giving each ray's last polygon (global index, -1 when the ray failed) in last[i]: the caller
// checks the end's polygon itself (any polygon under the end point, not one chosen beforehand).
API void nb_raycast_last(void* hp, int n, const int* sp, const float* s, const float* e, float* out, int* last,
                         int threads, int maxPath)
{
    Handle* h = (Handle*)hp;
    std::vector<dtNavMeshQuery*> qs(std::max(1, threads));
    for (auto& q : qs) q = newQuery(h, 256);
    parallel(n, threads, [&](int i, int k) {
        dtNavMeshQuery* q = qs[k];
        std::vector<dtPolyRef> path(maxPath);
        float* o = out + (size_t)i * 17;
        memset(o, 0, 17 * sizeof(float));
        last[i] = -1;
        const float* a = s + i * 3;
        const float* b = e + i * 3;
        float t = 0, nrm[3];
        int np = 0;
        dtPolyRef start = refOf(h, sp[i]);
        if (dtStatusFailed(q->raycast(start, a, b, &h->filter, &t, nrm, path.data(), &np, maxPath)) || np == 0) return;
        if (t < 1.0f || np >= maxPath) return;
        o[0] = 1;
        last[i] = giOf(h, path[np - 1]);
        const float L = dtVdist(a, b);
        for (int m = 0; m < np; m++) {
            const dtMeshTile* tile; const dtPoly* poly;
            h->mesh->getTileAndPolyByRefUnsafe(path[m], &tile, &poly);
            float vv[DT_VERTS_PER_POLYGON * 3];
            for (int v = 0; v < poly->vertCount; v++) dtVcopy(vv + v * 3, &tile->verts[poly->verts[v] * 3]);
            float t0, t1;
            if (!clipSeg(a, b, vv, poly->vertCount, t0, t1)) continue;
            int c = h->cls.empty() ? 0 : h->cls[giOf(h, path[m])];
            o[1 + (c & 15)] += (t1 - t0) * L;
            o[1 + 15] += (t1 - t0) * L * upShare(h, giOf(h, path[m]), a, b);
        }
    });
    for (auto q : qs) dtFreeNavMeshQuery(q);
}

// Detour's own path between points on given polygons, n at once: out[i * 4] = straight-path length (ground plane),
// swum yards of it, 1 if it reached ep, corner count. pts (optional, maxPts * 3 per query) gets the corners.
API void nb_path_batch(void* hp, int n, const int* sp, const float* s, const int* ep, const float* e, float* out,
                       float* pts, int maxPts, int threads)
{
    Handle* h = (Handle*)hp;
    std::vector<dtNavMeshQuery*> qs(std::max(1, threads));
    for (auto& q : qs) q = newQuery(h, 65535);
    parallel(n, threads, [&](int i, int k) {
        dtNavMeshQuery* q = qs[k];
        std::vector<dtPolyRef> cor(16384);
        float* o = out + (size_t)i * 4;
        o[0] = o[1] = o[2] = o[3] = 0;
        dtPolyRef a = refOf(h, sp[i]), b = refOf(h, ep[i]);
        int nc = 0;
        if (dtStatusFailed(q->findPath(a, b, s + i * 3, e + i * 3, &h->filter, cor.data(), &nc, (int)cor.size())) || !nc) return;
        o[2] = cor[nc - 1] == b ? 1.0f : 0.0f;
        const int cap = std::max(maxPts, 4096);
        std::vector<float> sp_(cap * 3);
        std::vector<unsigned char> fl(cap);
        std::vector<dtPolyRef> refs(cap);
        int m = 0;
        q->findStraightPath(s + i * 3, e + i * 3, cor.data(), nc, sp_.data(), fl.data(), refs.data(), &m, cap);
        float len = 0, swim = 0;
        for (int j = 0; j + 1 < m; j++) {
            float dx = sp_[(j + 1) * 3] - sp_[j * 3], dz = sp_[(j + 1) * 3 + 2] - sp_[j * 3 + 2];
            float d = sqrtf(dx * dx + dz * dz);
            len += d;
            unsigned char area = 0;
            if (refs[j]) h->mesh->getPolyArea(refs[j], &area);
            if (area == AREA_SWIM) swim += d;
        }
        o[0] = len; o[1] = swim; o[3] = (float)m;
        if (pts) memcpy(pts + (size_t)i * maxPts * 3, sp_.data(), sizeof(float) * 3 * std::min(m, maxPts));
    });
    for (auto q : qs) dtFreeNavMeshQuery(q);
}

// String-pulls a given corridor (global indices, in order) from s to e: corners to out (xyz), stats[0] ground-plane
// length, stats[1] swum yards. Returns the corner count (0: failed).
// Detour's own A* over a polygon graph (CSR, per-edge portal midpoints in world xyz, a price per node): a node's
// position is the midpoint it was first reached by, an edge costs the 3D distance from there to the next portal's midpoint,
// priced by its two polygons' mean price; the heuristic is hscale x the distance to the goal point. Returns the node
// count of the path written to `path` (start first), 0 if unreached; work = (settled, relaxed).
API int ng_dsearch(int n, const long long* astart, const int* ato, const float* emid, const float* price, int src,
                   const float* sp, int tgt, const float* tp, float hscale, int* path, int maxN, int* work)
{
    int settled = 0, relaxed = 0;
    std::vector<float> g(n, 1e30f), pos((size_t)n * 3);
    std::vector<int> pred(n, -1);
    std::vector<unsigned char> done(n, 0);
    typedef std::pair<float, int> QE;
    std::priority_queue<QE, std::vector<QE>, std::greater<QE>> pq;
    auto d3 = [](const float* a, const float* b) {
        float dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
        return sqrtf(dx * dx + dy * dy + dz * dz);
    };
    g[src] = 0;
    memcpy(&pos[(size_t)src * 3], sp, sizeof(float) * 3);
    pq.push(QE(hscale * d3(sp, tp), src));
    while (!pq.empty()) {
        int u = pq.top().second; pq.pop();
        if (done[u]) continue;
        done[u] = 1;
        settled++;
        if (u == tgt) break;
        for (long long j = astart[u]; j < astart[u + 1]; j++) {
            int v = ato[j];
            relaxed++;
            if (done[v]) continue;
            // As Detour: a polygon's position is the midpoint of the portal it was first reached by, and stays.
            if (g[v] >= 1e29f) memcpy(&pos[(size_t)v * 3], emid + j * 3, sizeof(float) * 3);
            const float* m = &pos[(size_t)v * 3];
            float c = g[u] + d3(&pos[(size_t)u * 3], m) * 0.5f * (price[u] + price[v]);
            if (v == tgt) c += d3(m, tp) * price[v];
            if (c < g[v]) {
                g[v] = c; pred[v] = u;
                pq.push(QE(c + (v == tgt ? 0.0f : hscale * d3(m, tp)), v));
            }
        }
    }
    work[0] = settled;
    work[1] = relaxed;
    if (pred[tgt] < 0 && tgt != src) return 0;
    std::vector<int> rev;
    for (int v = tgt; v >= 0; v = pred[v]) { rev.push_back(v); if (v == src) break; }
    int k = 0;
    for (int i = (int)rev.size() - 1; i >= 0 && k < maxN; i--) path[k++] = rev[i];
    return k;
}

// Detour findPath's polygon corridor (global indices) from s (polygon sp) to e (ep): its length, or 0 if failed.
API int nb_corridor(void* hp, int sp, const float* s, int ep, const float* e, int* out, int maxN)
{
    Handle* h = (Handle*)hp;
    dtNavMeshQuery* q = newQuery(h, 65535);
    std::vector<dtPolyRef> cor(maxN);
    int nc = 0;
    dtStatus st = q->findPath(refOf(h, sp), refOf(h, ep), s, e, &h->filter, cor.data(), &nc, maxN);
    dtFreeNavMeshQuery(q);
    if (dtStatusFailed(st)) return 0;
    for (int i = 0; i < nc; i++) out[i] = giOf(h, cor[i]);
    return nc;
}

API int nb_straight(void* hp, const int* corridor, int n, const float* s, const float* e, float* out, int maxPts,
                    float* stats)
{
    Handle* h = (Handle*)hp;
    std::vector<dtPolyRef> cor(n);
    for (int i = 0; i < n; i++) cor[i] = refOf(h, corridor[i]);
    std::vector<unsigned char> fl(maxPts);
    std::vector<dtPolyRef> refs(maxPts);
    int m = 0;
    if (dtStatusFailed(h->query->findStraightPath(s, e, cor.data(), n, out, fl.data(), refs.data(), &m, maxPts))) return 0;
    float len = 0, swim = 0;
    for (int j = 0; j + 1 < m; j++) {
        float dx = out[(j + 1) * 3] - out[j * 3], dz = out[(j + 1) * 3 + 2] - out[j * 3 + 2];
        float d = sqrtf(dx * dx + dz * dz);
        len += d;
        unsigned char area = 0;
        if (refs[j]) h->mesh->getPolyArea(refs[j], &area);
        if (area == AREA_SWIM) swim += d;
    }
    stats[0] = len; stats[1] = swim;
    return m;
}

// Nearest polygon (global index, -1 none) and point on it for n points (Recast xyz) within ext.
API void nb_nearest_batch(void* hp, int n, const float* p, const float* ext, int* gi, float* pt, int threads)
{
    Handle* h = (Handle*)hp;
    std::vector<dtNavMeshQuery*> qs(std::max(1, threads));
    for (auto& q : qs) q = newQuery(h, 64);
    parallel(n, threads, [&](int i, int k) {
        dtPolyRef r = 0;
        if (dtStatusFailed(qs[k]->findNearestPoly(p + i * 3, ext, &h->filter, &r, pt + i * 3)) || !r) { gi[i] = -1; return; }
        gi[i] = giOf(h, r);
    });
    for (auto q : qs) dtFreeNavMeshQuery(q);
}

// Adds the 3D yards of leg a-b over each polygon class to co[16], by a raycast from polygon start (a leg of a
// string-pulled path stays on the mesh; if the ray stops short, the rest goes to the start polygon's class).
static void classLengths(Handle* h, dtNavMeshQuery* q, dtPolyRef start, const float* a, const float* b, float* co)
{
    const float L = dtVdist(a, b);
    if (L < 1e-4f || !start) return;
    dtPolyRef path[512];
    int np = 0;
    float t = 0, nrm[3];
    float got = 0;
    if (dtStatusSucceed(q->raycast(start, a, b, &h->filter, &t, nrm, path, &np, 512))) {
        for (int m = 0; m < np; m++) {
            const dtMeshTile* tile; const dtPoly* poly;
            h->mesh->getTileAndPolyByRefUnsafe(path[m], &tile, &poly);
            float vv[DT_VERTS_PER_POLYGON * 3];
            for (int v = 0; v < poly->vertCount; v++) dtVcopy(vv + v * 3, &tile->verts[poly->verts[v] * 3]);
            float t0, t1;
            if (!clipSeg(a, b, vv, poly->vertCount, t0, t1)) continue;
            int c = h->cls.empty() ? 0 : h->cls[giOf(h, path[m])];
            co[c & 15] += (t1 - t0) * L;
            co[15] += (t1 - t0) * L * upShare(h, giOf(h, path[m]), a, b);
            got += (t1 - t0) * L;
        }
    }
    if (got < L) co[h->cls.empty() ? 0 : h->cls[giOf(h, start)] & 15] += L - got;
}

// For each region: string-pulled paths between every pair of its gates, through its own polygons only.
// Polygon graph: CSR (astart[P + 1], ato, aw: centre-to-centre weights). region[P]. Gates: gstart[R + 1] into
// gpoly / gpt (Recast xyz). out (per region, its gates g x g, row-major, from goff[r]): length (ground plane, -1 if
// none); cls (16 per entry) its yards over polygons of each class (nb_set_class; each straight leg raycast and split
// by polygon, 3D); bends the corner count minus 2 (interior corners).
API void nb_region_cliques(void* hp, int P, const long long* astart, const int* ato, const float* aw, const int* region,
                           int R, const int* gstart, const int* gpoly, const float* gpt, const long long* goff,
                           float* len, float* cls, int* bends, int threads)
{
    Handle* h = (Handle*)hp;
    std::vector<dtNavMeshQuery*> qs(std::max(1, threads));
    for (auto& q : qs) q = newQuery(h, 64);
    parallel(R, threads, [&](int r, int k) {
        int g0 = gstart[r], g1 = gstart[r + 1], G = g1 - g0;
        if (G < 2) return;
        std::vector<int> local;          // the region's polygons, by BFS from its first gate
        std::unordered_map<int, int> idx;
        local.push_back(gpoly[g0]); idx[gpoly[g0]] = 0;
        for (size_t u = 0; u < local.size(); u++)
            for (long long j = astart[local[u]]; j < astart[local[u] + 1]; j++) {
                int v = ato[j];
                if (region[v] == r && !idx.count(v)) { idx[v] = (int)local.size(); local.push_back(v); }
            }
        const int N = (int)local.size();
        std::vector<float> dist(N);
        std::vector<int> pred(N);
        std::vector<dtPolyRef> cor;
        std::vector<float> sp(2048 * 3);
        std::vector<unsigned char> fl(2048);
        std::vector<dtPolyRef> refs(2048);
        for (int a = 0; a < G; a++) {
            auto ia = idx.find(gpoly[g0 + a]);
            if (ia == idx.end()) continue;
            std::fill(dist.begin(), dist.end(), 1e30f);
            std::fill(pred.begin(), pred.end(), -1);
            typedef std::pair<float, int> QE;
            std::priority_queue<QE, std::vector<QE>, std::greater<QE>> pq;
            dist[ia->second] = 0; pq.push(QE(0, ia->second));
            while (!pq.empty()) {
                QE t = pq.top(); pq.pop();
                if (t.first > dist[t.second]) continue;
                int u = local[t.second];
                for (long long j = astart[u]; j < astart[u + 1]; j++) {
                    auto it = idx.find(ato[j]);
                    if (it == idx.end()) continue;
                    float nd = t.first + aw[j];
                    if (nd < dist[it->second]) { dist[it->second] = nd; pred[it->second] = t.second; pq.push(QE(nd, it->second)); }
                }
            }
            for (int b = 0; b < G; b++) {
                long long o = goff[r] + (long long)a * G + b;
                len[o] = -1; bends[o] = 0;
                float* co = cls + o * 16;
                for (int c = 0; c < 16; c++) co[c] = 0;
                if (a == b) { len[o] = 0; continue; }
                auto ib = idx.find(gpoly[g0 + b]);
                if (ib == idx.end() || dist[ib->second] >= 1e29f) continue;
                cor.clear();
                for (int v = ib->second; v >= 0; v = pred[v]) cor.push_back(refOf(h, local[v]));
                std::reverse(cor.begin(), cor.end());
                int m = 0;
                const float* pa = gpt + (size_t)(g0 + a) * 3;
                const float* pb = gpt + (size_t)(g0 + b) * 3;
                if (dtStatusFailed(qs[k]->findStraightPath(pa, pb, cor.data(), (int)cor.size(), sp.data(), fl.data(),
                                                           refs.data(), &m, 2048))) continue;
                if (m < 2) {
                    // Two gates at one point (a cut beside a gate): findStraightPath merges the coincident end into
                    // the start and returns one point. The link is real: price it a token 0.01 yd, so that no
                    // overlay drops it as "no entry".
                    if (m == 1 && dtVdist(pa, pb) < 0.05f) {
                        int c = h->cls.empty() ? 0 : h->cls[giOf(h, cor[0])];
                        co[c & 15] = 0.01f;
                        len[o] = 0.01f;
                    }
                    continue;
                }
                float L = 0;
                for (int j = 0; j + 1 < m; j++) {
                    float dx = sp[(j + 1) * 3] - sp[j * 3], dz = sp[(j + 1) * 3 + 2] - sp[j * 3 + 2];
                    L += sqrtf(dx * dx + dz * dz);
                    classLengths(h, qs[k], refs[j], sp.data() + j * 3, sp.data() + (j + 1) * 3, co);
                }
                len[o] = L; bends[o] = m - 2;
            }
        }
    });
    for (auto q : qs) dtFreeNavMeshQuery(q);
}

// ================================================================ Stage 2: plain graph algorithms (no mesh)

// Regions: polygons grown from seeds (in index order) over the CSR graph, through neighbours with the same key, while
// within radius (2D) of the seed's centre. region[P] out; returns the region count. skip[i]: never in any (-1).
API int ng_regions(int P, const long long* astart, const int* ato, const long long* key, const float* centre,
                   const unsigned char* skip, float radius, int* region)
{
    for (int i = 0; i < P; i++) region[i] = -1;
    int R = 0;
    std::vector<int> stack;
    const float r2 = radius * radius;
    for (int s = 0; s < P; s++) {
        if (region[s] >= 0 || skip[s]) continue;
        region[s] = R;
        stack.assign(1, s);
        const float sx = centre[s * 3], sy = centre[s * 3 + 1];
        while (!stack.empty()) {
            int u = stack.back(); stack.pop_back();
            for (long long j = astart[u]; j < astart[u + 1]; j++) {
                int v = ato[j];
                if (region[v] >= 0 || skip[v] || key[v] != key[s]) continue;
                float dx = centre[v * 3] - sx, dy = centre[v * 3 + 1] - sy;
                if (dx * dx + dy * dy > r2) continue;
                region[v] = R;
                stack.push_back(v);
            }
        }
        R++;
    }
    return R;
}

// Boundary-to-boundary costs inside cells: for each cell c, from each of its boundary vertices, a search over the
// vertices of cell c only (cell[v] == c; CSR astart/ato/aw over all V vertices, directed). bstart[C + 1] into bvert;
// out from boff[c]: b x b costs row-major (-1: none), hops the edge count of each.
API void ng_cliques(int V, const long long* astart, const int* ato, const float* aw, const int* cell, int C,
                    const int* bstart, const int* bvert, const long long* boff, float* out, int* hops, int threads)
{
    parallel(C, threads, [&](int c, int k) {
        int b0 = bstart[c], b1 = bstart[c + 1], B = b1 - b0;
        if (B == 0) return;
        std::unordered_map<int, float> dist;
        std::unordered_map<int, int> nh;
        typedef std::pair<float, int> QE;
        for (int a = 0; a < B; a++) {
            dist.clear(); nh.clear();
            std::priority_queue<QE, std::vector<QE>, std::greater<QE>> pq;
            dist[bvert[b0 + a]] = 0; nh[bvert[b0 + a]] = 0; pq.push(QE(0, bvert[b0 + a]));
            while (!pq.empty()) {
                QE t = pq.top(); pq.pop();
                if (t.first > dist[t.second]) continue;
                for (long long j = astart[t.second]; j < astart[t.second + 1]; j++) {
                    int v = ato[j];
                    if (cell[v] != c) continue;
                    float nd = t.first + aw[j];
                    auto it = dist.find(v);
                    if (it == dist.end() || nd < it->second) { dist[v] = nd; nh[v] = nh[t.second] + 1; pq.push(QE(nd, v)); }
                }
            }
            for (int b = 0; b < B; b++) {
                long long o = boff[c] + (long long)a * B + b;
                auto it = dist.find(bvert[b0 + b]);
                out[o] = it == dist.end() ? -1.0f : it->second;
                hops[o] = it == dist.end() ? 0 : nh[bvert[b0 + b]];
            }
        }
    });
}

// End tables (Stage 3's packer): for each cell c, from each of its vertices (sstart[C + 1] into svert), a search over
// the vertices of cell c only, as ng_cliques; out from toff[c]: (sources x boundary vertices) costs row-major, -1 none.
API void ng_tables(int V, const long long* astart, const int* ato, const float* aw, const int* cell, int C,
                   const int* sstart, const int* svert, const int* bstart, const int* bvert, const long long* toff,
                   float* out, int threads)
{
    parallel(C, threads, [&](int c, int k) {
        int s0 = sstart[c], S = sstart[c + 1] - s0;
        int b0 = bstart[c], B = bstart[c + 1] - b0;
        if (B == 0 || S == 0) return;
        std::unordered_map<int, float> dist;
        typedef std::pair<float, int> QE;
        for (int a = 0; a < S; a++) {
            dist.clear();
            std::priority_queue<QE, std::vector<QE>, std::greater<QE>> pq;
            dist[svert[s0 + a]] = 0; pq.push(QE(0, svert[s0 + a]));
            while (!pq.empty()) {
                QE t = pq.top(); pq.pop();
                if (t.first > dist[t.second]) continue;
                for (long long j = astart[t.second]; j < astart[t.second + 1]; j++) {
                    int v = ato[j];
                    if (cell[v] != c) continue;
                    float nd = t.first + aw[j];
                    auto it = dist.find(v);
                    if (it == dist.end() || nd < it->second) { dist[v] = nd; pq.push(QE(nd, v)); }
                }
            }
            for (int b = 0; b < B; b++) {
                auto it = dist.find(bvert[b0 + b]);
                out[toff[c] + (long long)a * B + b] = it == dist.end() ? -1.0f : it->second;
            }
        }
    });
}

// One search on a CSR graph (directed): sources with starting costs, optional mask (vertices with mask 0 left out)
// and a heuristic target point (A*; pass ntgt 0 for plain Dijkstra over everything reachable). Stops when every
// target is settled. dist/pred out (V each); returns settled vertex count.
API int ng_search(int V, const long long* astart, const int* ato, const float* aw, const float* xy,
                  int nsrc, const int* src, const float* src_d, const unsigned char* mask,
                  int ntgt, const int* tgt, float hx, float hy, float hscale, float* dist, int* pred)
{
    for (int i = 0; i < V; i++) { dist[i] = 1e30f; pred[i] = -1; }
    std::vector<unsigned char> done(V, 0), want(V, 0);
    int left = 0;
    for (int i = 0; i < ntgt; i++) if (!want[tgt[i]]) { want[tgt[i]] = 1; left++; }
    typedef std::pair<float, int> QE;
    std::priority_queue<QE, std::vector<QE>, std::greater<QE>> pq;
    auto hf = [&](int v) {
        if (hscale <= 0) return 0.0f;
        float dx = xy[v * 2] - hx, dy = xy[v * 2 + 1] - hy;
        return hscale * sqrtf(dx * dx + dy * dy);
    };
    for (int i = 0; i < nsrc; i++)
        if (src_d[i] < dist[src[i]]) { dist[src[i]] = src_d[i]; pq.push(QE(src_d[i] + hf(src[i]), src[i])); }
    int settled = 0;
    while (!pq.empty()) {
        QE t = pq.top(); pq.pop();
        int u = t.second;
        if (done[u]) continue;
        done[u] = 1; settled++;
        if (want[u] && --left == 0 && ntgt > 0) break;
        for (long long j = astart[u]; j < astart[u + 1]; j++) {
            int v = ato[j];
            if (mask && !mask[v]) continue;
            float nd = dist[u] + aw[j];
            if (nd < dist[v]) { dist[v] = nd; pred[v] = u; pq.push(QE(nd + hf(v), v)); }
        }
    }
    return settled;
}

// For n points (Recast xyz): 1 if some polygon the filter takes comes within `half` (ground plane) of it, at any height
// within dy of it, else 0.
API void nb_onmesh(void* hp, int n, const float* p, float half, float dy, unsigned char* out, int threads)
{
    Handle* h = (Handle*)hp;
    std::vector<dtNavMeshQuery*> qs(std::max(1, threads));
    for (auto& q : qs) q = newQuery(h, 64);
    parallel(n, threads, [&](int i, int k) {
        const float ext[3] = {half, dy, half};
        dtPolyRef polys[128];
        int m = 0;
        out[i] = 0;
        qs[k]->queryPolygons(p + i * 3, ext, &h->filter, polys, &m, 128);
        for (int j = 0; j < m; j++) {
            float cp[3];
            bool over = false;
            if (dtStatusFailed(qs[k]->closestPointOnPoly(polys[j], p + i * 3, cp, &over))) continue;
            float dx = cp[0] - p[i * 3], dz = cp[2] - p[i * 3 + 2];
            if (dx * dx + dz * dz <= half * half) { out[i] = 1; return; }
        }
    });
    for (auto q : qs) dtFreeNavMeshQuery(q);
}

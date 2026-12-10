#!/usr/bin/env python3
"""Visual QA: automated clipping / floating / grounding review (team Visual QA).

    pip install -r scripts/requirements-meshes.txt      # numpy, scipy, trimesh, pillow
    python3 scripts/visual-qa.py                         # full review -> docs/qa/visual-qa.md
    python3 scripts/visual-qa.py --out-dir build/visual-qa   # (check.sh) report + sheets elsewhere
    python3 scripts/visual-qa.py --only meshes,heroes    # some checks (meshes, heroes, ground, anim)
    python3 scripts/visual-qa.py --strict                # exit 1 when there are errors

Five checks, all on the real geometry (assets/models/meshes/*.glb) placed with
the real runtime offsets. scripts/visual-qa.luau runs the game's own assembly
code (server BotModel / MeshSuit / ClassGear / HeroDecor / ArenaBuilder /
PoiModels, client MeshModels / MeshDress / GroundMeshes / GroundScatter /
BotAnimator / Rig / BossAnim) headless under Lune and exports every placed
part; this script measures it:

 1. meshes   per glb: pieces sunk inside other pieces of the same model (face
             pieces in the head, a weapon in the body), buried details (closed
             components almost fully inside others) and deep interpenetration
             between pieces that are not joined (parent / child joints may
             overlap). Generalised winding number inside test on surface
             samples, depth from a KD-tree of the other surface, tolerances
             scaled by the model size.
 2. heroes   Herd Suit per class (MeshSuit body + class suit + weapon mesh,
             ClassGear hat / face / back, saddle, sash) in the mesh look and the
             Classic part look, the Ascension looks, and every class x skin
             accessory on the R15 avatar (HeroDecor): each item must not sink
             into the body (fraction of its surface inside) nor float (gap to
             the body or the gear it sits on); aura accessories may float.
 3. ground   per map (ArenaBuilder layout, seed 1234): MeshDress landmarks,
             props and objectives (portal, extraction gate, vault and every
             objective POI, also the gate on each plateau), GroundMeshes and
             GroundScatter: lowest point vs the ground height under it
             (plateaus / ramps, Biomes.heightAt) -> floating; how deep the
             object goes below the ground -> buried.
 4. anim     hero BotAnimator poses (walk cycle, attack frames, ability,
             hit, downed, revive) and every BossAnim clip (wind-up and strike
             keys): parts through the ground plane, and pieces passing through
             each other deeper than at rest (non-adjacent bones only).
 5. report   docs/qa/visual-qa.md (counts, worst offenders, every finding) and
             contact sheets assets/previews/qa_<check>.png (worst first, the
             offending item drawn red; small palette PNGs).

Without numpy / scipy / trimesh / pillow it prints a SKIPPED note and exits 0;
without Lune only the mesh check runs. Output is deterministic.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
try:
    import numpy as np
    import trimesh
    from PIL import Image, ImageDraw, ImageFont
    from scipy.spatial import cKDTree
except ImportError as exc:  # pragma: no cover
    print(f"visual-qa: SKIPPED (missing Python package '{exc.name}'; pip install -r scripts/requirements-meshes.txt)")
    sys.exit(0)

MESH_DIR = os.path.join(ROOT, "assets", "models", "meshes")
MESH_INFO = json.load(open(os.path.join(MESH_DIR, "meshes.json")))

# Thresholds (studs unless noted; "rel" = fraction of the model / item height)
TH = {
    "depth_rel": 0.012,  # a sample counts as inside only deeper than this x model size
    "sunk_vis": 0.15,  # piece: visible surface fraction below this -> sunk
    "buried_vis": 0.03,  # component (closed shell): visible fraction below this -> buried detail
    "pen_rel": 0.10,  # non-joined pieces: penetration deeper than this x the smaller piece
    "pen_frac": 0.04,  # ... over at least this fraction of the piece's surface
    "gear_sunk": 0.95,  # gear item: surface fraction inside the body above this -> sunk (bands may wrap)
    "gear_gap": 0.25,  # gear item: gap to the body / its gear above this (x rig scale) -> floating
    "ground_float": 0.30,  # lowest point above the ground by more than this (+2% height) -> floating
    #   (0.3: GroundScatter's designed lifts and the terrain's smoothing; relief bumps are ground)
    "ground_buried_rel": 0.40,  # deeper below the ground than this x height -> buried
    "ground_buried_abs": 0.35,  # ... and at least this many studs
    "pose_ground": 0.30,  # posed part below the ground plane by more than this (x rig scale)
    "pose_pen_rel": 0.12,  # posed pieces: penetration grows by more than this x the smaller piece
    "pose_pen_frac": 0.06,  # ... over this much more of its surface than at rest
}

AURA = "aura"
FLOATS_BY_DESIGN = ("halo", "cloud")  # accessory ids that hover on purpose

# --------------------------------------------------------------------------- geometry


def _closed(m):
    m = trimesh.Trimesh(m.vertices, m.faces, process=False)
    return np.asarray(m.vertices, float), np.asarray(m.faces, np.int64)


def _unit_shapes():
    box = trimesh.creation.box(extents=(2, 2, 2))
    wedge = trimesh.convex.convex_hull(np.array([(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1), (-1, 1, 1), (1, 1, 1)], float))
    corner = trimesh.convex.convex_hull(np.array([(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1), (1, 1, -1)], float))
    sph = trimesh.creation.icosphere(subdivisions=2, radius=1.0)
    cyl = trimesh.creation.cylinder(radius=1.0, height=2.0, sections=16)
    cyl.apply_transform(trimesh.transformations.rotation_matrix(math.pi / 2, (0, 1, 0)))
    return {"Block": _closed(box), "Wedge": _closed(wedge), "CornerWedge": _closed(corner), "Ball": _closed(sph),
            "Egg": _closed(sph), "Cylinder": _closed(cyl)}


SHAPES = _unit_shapes()
_GLB: dict = {}


def glb(name):
    """{piece: (V, F, center, size)} in the glb frame (feet at Y = 0)."""
    if name not in _GLB:
        path = os.path.join(MESH_DIR, name + ".glb")
        out = {}
        if os.path.exists(path):
            sc = trimesh.load(path, force="scene")
            for node in sc.graph.nodes_geometry:
                T, g = sc.graph[node]
                m = sc.geometry[g]
                V = trimesh.transform_points(np.asarray(m.vertices, float), T)
                F = np.asarray(m.faces, np.int64)
                lo, hi = V.min(0), V.max(0)
                out[node] = (V, F, (lo + hi) / 2, hi - lo)
        _GLB[name] = out
    return _GLB[name]


def cf_split(c):
    return np.asarray(c[0:3], float), np.asarray(c[3:12], float).reshape(3, 3)


class Geo:
    """A closed triangle mesh in world space (+ what it is)."""

    __slots__ = ("V", "F", "lo", "hi", "label", "color", "area", "_kd", "_samp")

    def __init__(self, V, F, label="", color=(200, 200, 200)):
        self.V, self.F = V, F
        self.lo, self.hi = V.min(0), V.max(0)
        self.label = label
        self.color = color
        tri = V[F]
        self.area = float(np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1).sum() / 2)
        self._kd = None
        self._samp = None

    def tris(self):
        return self.V[self.F]

    def samples(self, n=None):
        if self._samp is None or (n and len(self._samp) < n):
            k = n or int(np.clip(self.area * 40, 40, 400))
            self._samp = sample_surface(self.V, self.F, k, seed=len(self.F) * 7 + k)
        return self._samp if not n else self._samp[:n]

    def kd(self):
        if self._kd is None:
            pts = np.concatenate([self.V, sample_surface(self.V, self.F, int(np.clip(self.area * 60, 200, 4000)), seed=3)])
            self._kd = cKDTree(pts)
        return self._kd


def part_geo(p, label=None, cf=None):
    """Geo of an exported part record (a MeshPart: its glb piece, re-centred and
    sized like the importer + MeshModels/MeshSuit; else the Roblox primitive)."""
    pos, R = cf_split(cf if cf is not None else p["cf"])
    size = np.asarray(p["size"], float)
    col = tuple(p.get("color") or (190, 190, 200))
    if p.get("shape") == "Mesh" and p.get("mesh"):
        pc = glb(p["mesh"]).get(p.get("piece"))
        if pc is None:
            return None
        V, F, c, s = pc
        k = np.where(s > 1e-6, size / np.maximum(s, 1e-6), 1.0)
        W = ((V - c) * k) @ R.T + pos
        return Geo(W, F, label or p.get("n", ""), col)
    shape = p.get("shape", "Block")
    V, F = SHAPES.get(shape, SHAPES["Block"])
    if shape == "Ball":
        size = np.full(3, size.min())
    elif shape == "Cylinder":
        d = min(size[1], size[2])
        size = np.array([size[0], d, d])
    W = (V * (size / 2)) @ R.T + pos
    return Geo(W, F, label or p.get("n", ""), col)


def sample_surface(V, F, n, seed=0):
    tri = V[F]
    a = np.linalg.norm(np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0]), axis=1)
    if a.sum() <= 0:
        return V[:n].copy()
    rng = np.random.default_rng(seed)
    idx = rng.choice(len(F), size=n, p=a / a.sum())
    u, v = rng.random(n), rng.random(n)
    flip = u + v > 1
    u[flip], v[flip] = 1 - u[flip], 1 - v[flip]
    t = tri[idx]
    return t[:, 0] + (t[:, 1] - t[:, 0]) * u[:, None] + (t[:, 2] - t[:, 0]) * v[:, None]


def winding(P, T):
    """Generalised winding number of points P (n,3) w.r.t. triangles T (m,3,3)."""
    out = np.zeros(len(P))
    if len(P) == 0 or len(T) == 0:
        return out
    step = max(1, int(1_500_000 // max(1, len(T))))
    for i in range(0, len(P), step):
        p = P[i:i + step, None, :]
        a, b, c = T[None, :, 0] - p, T[None, :, 1] - p, T[None, :, 2] - p
        la, lb, lc = np.linalg.norm(a, axis=2), np.linalg.norm(b, axis=2), np.linalg.norm(c, axis=2)
        det = np.einsum("ijk,ijk->ij", a, np.cross(b, c))
        div = la * lb * lc + np.einsum("ijk,ijk->ij", a, b) * lc + np.einsum("ijk,ijk->ij", b, c) * la + np.einsum("ijk,ijk->ij", c, a) * lb
        out[i:i + step] = np.arctan2(det, div).sum(1) / (2 * math.pi)
    return out


def inside_depth(P, geos, tol):
    """-> (inside mask, depth) of points P in the union of geos (depth = distance
    to the surface of the geo they are inside; only counted deeper than tol)."""
    ins = np.zeros(len(P), bool)
    depth = np.zeros(len(P))
    for g in geos:
        m = np.all((P >= g.lo - 1e-6) & (P <= g.hi + 1e-6), axis=1)
        if not m.any():
            continue
        idx = np.nonzero(m)[0]
        w = winding(P[idx], g.tris())
        hit = idx[np.abs(w) > 0.5]
        if len(hit):
            d = g.kd().query(P[hit])[0]
            depth[hit] = np.maximum(depth[hit], d)
    ins = depth > tol
    return ins, depth


def gap_to(P, geos):
    best = np.inf
    for g in geos:
        best = min(best, float(g.kd().query(P)[0].min()))
    return best


# --------------------------------------------------------------------------- findings

FINDINGS: list[dict] = []
SCENES: dict = {}


def finding(check, subject, item, kind, value, limit, detail="", scene=None, unit=""):
    score = value / limit if limit else value
    sev = "error" if score >= 2.0 else "warn"
    f = dict(check=check, subject=subject, item=item, kind=kind, value=float(value), limit=float(limit), score=float(score),
             severity=sev, detail=detail, unit=unit, id=len(FINDINGS))
    FINDINGS.append(f)
    if scene is not None:
        SCENES[f["id"]] = scene
    return f


# --------------------------------------------------------------------------- 1. meshes


def piece_meta(name):
    return {pc["name"]: pc for pc in MESH_INFO[name].get("pieces", [])}


def parent_of(meta, piece):
    pc = meta.get(piece, {})
    if pc.get("cond") and pc.get("bone"):
        return pc["bone"]  # face pieces ride the piece their eyes sit on
    par = pc.get("parent")
    return par if par else ("body" if piece != "body" else None)


def joined(meta, a, b):
    """Joint-adjacent pieces may overlap: parent / child, a piece and the bone it
    rides, siblings riding the same joint point (face sets), or root-level pieces
    meeting the body."""
    pa, pb = parent_of(meta, a), parent_of(meta, b)
    if pa == b or pb == a:
        return True
    ma, mb = meta.get(a, {}), meta.get(b, {})
    if ma.get("cond") or mb.get("cond"):
        return pa == pb or pa == b or pb == a
    return False


def cond_ok(occ_cond, cond):
    return occ_cond is None or occ_cond == cond


def check_meshes(names):
    t0 = time.time()
    for name in names:
        meta = piece_meta(name)
        pieces = glb(name)
        if not pieces:
            continue
        allV = np.concatenate([p[0] for p in pieces.values()])
        # inside-out winding (Roblox culls back faces, so the mesh looks inverted)
        vol = 0.0
        for V, F, _, _ in pieces.values():
            a, b, c = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
            vol += float((a * np.cross(b, c)).sum()) / 6
        if vol <= 0:
            finding("meshes", name, "all pieces", "wound inside-out (outer faces culled)", 1.0, 0.5,
                    f"signed volume {vol:.2f}")
        diag = float(np.linalg.norm(allV.max(0) - allV.min(0)))
        tol = TH["depth_rel"] * diag
        comps = []  # (piece, cond, Geo)
        for pn, (V, F, _, _) in pieces.items():
            m = trimesh.Trimesh(V, F, process=False)
            m.merge_vertices(merge_tex=True, merge_norm=True)
            parts = m.split(only_watertight=False) if len(m.faces) > 0 else []
            for sub in parts:
                comps.append((pn, meta.get(pn, {}).get("cond"), Geo(np.asarray(sub.vertices, float), np.asarray(sub.faces, np.int64), pn)))
        total_area = sum(g.area for _, _, g in comps) or 1.0
        samples = []
        for i, (pn, cond, g) in enumerate(comps):
            n = int(np.clip(g.area / total_area * 4000, 16, 300))
            samples.append(g.samples(n))
        # per component: inside which other components
        inside_any = [np.zeros(len(s), bool) for s in samples]
        inside_other_piece = [np.zeros(len(s), bool) for s in samples]
        pen = {}  # (piece a, piece b) -> [inside count, total, max depth]
        for i, (pn, cond, g) in enumerate(comps):
            P = samples[i]
            for j, (qn, qcond, h) in enumerate(comps):
                if i == j or not cond_ok(qcond, cond):
                    continue
                if qcond is not None and cond is not None and qcond != cond:
                    continue
                ins, depth = inside_depth(P, [h], tol)
                if not ins.any():
                    continue
                inside_any[i] |= ins
                if qn != pn:
                    inside_other_piece[i] |= ins
                    e = pen.setdefault((pn, qn), [0, 0, 0.0])
                    e[0] += int(ins.sum())
                    e[2] = max(e[2], float(depth[ins].max()))
        # totals per piece
        tot = {}
        vis = {}
        for i, (pn, cond, g) in enumerate(comps):
            tot[pn] = tot.get(pn, 0) + len(samples[i])
            vis[pn] = vis.get(pn, 0) + int((~inside_other_piece[i]).sum())
        for (a, b), e in pen.items():
            e[1] = tot[a]
        sizes = {pn: float(np.linalg.norm(p[3])) for pn, p in pieces.items()}
        for pn in pieces:
            v = vis[pn] / max(1, tot[pn])
            if v < TH["sunk_vis"]:
                finding("meshes", name, pn, "piece sunk inside other pieces", 1 - v, 1 - TH["sunk_vis"],
                        f"{v:.0%} of its surface visible", scene=("mesh", name, [pn]))
        for i, (pn, cond, g) in enumerate(comps):
            v = 1 - inside_any[i].mean()
            if v < TH["buried_vis"] and g.area > 1e-4 * total_area:
                finding("meshes", name, f"{pn} (shell {i}, {len(g.F)} tris)", "buried detail (hidden shell)", 1 - v, 1 - TH["buried_vis"],
                        f"{v:.1%} visible; wasted triangles or a sunk detail", scene=("mesh", name, [pn]))
        for (a, b), (cnt, n, dmax) in pen.items():
            if joined(meta, a, b):
                continue
            frac = cnt / max(1, n)
            lim = TH["pen_rel"] * min(sizes[a], sizes[b])
            if frac >= TH["pen_frac"] and dmax > lim:
                finding("meshes", name, f"{a} in {b}", "interpenetration (not a joint)", dmax, lim,
                        f"{frac:.0%} of {a} inside {b}, {dmax:.2f} studs deep", scene=("mesh", name, [a]), unit="studs")
    return time.time() - t0


# --------------------------------------------------------------------------- 2. heroes

GROUP_BY_NAME = {"Saddle": "saddle", "SaddleTrim": "saddle", "Stud": "saddle", "Sash": "sash", "Buckle": "sash"}


def item_key(p):
    if p.get("g"):
        return p["g"]
    return GROUP_BY_NAME.get(p.get("n"), "misc:" + str(p.get("n")))


def contact(items, body, others, tol, n=500):
    P = np.concatenate([g.samples() for g in items])
    if len(P) > n:
        P = P[np.linspace(0, len(P) - 1, n).astype(int)]
    ins, depth = inside_depth(P, body, tol)
    frac = float(ins.mean())
    dmax = float(depth.max()) if len(depth) else 0.0
    gap_body = 0.0 if ins.any() or (depth > 0).any() else gap_to(P, body)
    gap_any = gap_body
    if gap_body > 0 and others:
        gap_any = min(gap_body, gap_to(P, others))
    return frac, dmax, gap_body, gap_any


def check_assembly(subject, parts, view, scale, attach=None):
    """One assembled look: body + gear items."""
    if view == "mesh":
        vis = [p for p in parts if p.get("set") != "parts"]
        is_body = lambda p: p.get("mesh") == "hero_elephant" and p.get("cond") in (None, "calm")  # noqa: E731
        vis = [p for p in vis if not (p.get("mesh") == "hero_elephant" and p.get("cond") not in (None, "calm"))]
    elif view == "parts":
        vis = [p for p in parts if p.get("set") != "mesh"]
        is_body = lambda p: p.get("set") == "parts" and not p.get("g")  # noqa: E731
    else:  # avatar
        vis = parts
        is_body = lambda p: p.get("g") == "avatar"  # noqa: E731
    body_parts = [p for p in vis if is_body(p)]
    body = [g for g in (part_geo(p) for p in body_parts) if g is not None]
    groups: dict[str, list] = {}
    for p in vis:
        if not is_body(p):
            groups.setdefault(item_key(p), []).append(p)
    geos = {k: [g for g in (part_geo(p, k) for p in ps) if g is not None] for k, ps in groups.items()}
    tol = 0.04 * scale
    res = {}
    for k, gs in geos.items():
        if not gs:
            continue
        others = [g for k2, g2 in geos.items() if k2 != k for g in g2]
        frac, dmax, gap_b, gap = contact(gs, body, others, tol)
        res[k] = (frac, dmax, gap)
        scene = ("assembly", subject, view, k)
        if frac > TH["gear_sunk"]:
            finding("heroes", subject, f"{k} [{view}]", "gear sunk inside the body", frac, TH["gear_sunk"],
                    f"{frac:.0%} of its surface inside, {dmax:.2f} studs deep", scene=scene)
        aura = k.startswith("acc:") and (attach == AURA or any(w in k for w in FLOATS_BY_DESIGN))
        lim = TH["gear_gap"] * scale
        if gap > lim and not aura:
            finding("heroes", subject, f"{k} [{view}]", "gear floating (detached)", gap, lim,
                    f"{gap:.2f} studs from the body and the other gear", scene=scene, unit="studs")
    return res


def check_heroes(scene):
    t0 = time.time()
    rows = []
    for rec in scene.get("heroes", []):
        if rec["kind"] == "suitskin":
            subj = f"{rec['class']} / {rec['skin']} (Herd Suit)"
        else:
            subj = f"{rec['class']}" + (f" ({rec['kind']} {rec['skin']})" if rec["kind"] == "asc" else " (Herd Suit)")
        SCENES_DATA[subj] = rec
        s = float(rec.get("scale") or 1)
        for view in ("mesh", "parts"):
            r = check_assembly(subj, rec["parts"], view, s, rec.get("attach"))
            rows.append((subj, view, r))
    for rec in scene.get("avatars", []):
        subj = f"{rec['class']} / {rec.get('skin') or 'default'} (avatar)"
        SCENES_DATA[subj] = rec
        r = check_assembly(subj, rec["parts"], "avatar", 1.0, rec.get("attach"))
        rows.append((subj, "avatar", r))
    return time.time() - t0, rows


SCENES_DATA: dict = {}

# --------------------------------------------------------------------------- 3. ground


def height_at(plateaus, X, Z, ramp_len=16.0):
    """Vectorised Biomes.heightAt / ArenaHeight.at."""
    best = np.zeros_like(X, dtype=float)
    for p in plateaus:
        dx, dz = X - p["x"], Z - p["z"]
        d = np.sqrt(dx * dx + dz * dz)
        best = np.where(d <= p["r"], np.maximum(best, p["h"]), best)
        ring = (d > p["r"]) & (d <= p["r"] + ramp_len)
        if ring.any():
            a = np.arctan2(dz, dx)
            for ra in p.get("ramps") or []:
                da = np.abs(np.mod(a - ra + math.pi, 2 * math.pi) - math.pi)
                on = ring & (da * p["r"] <= p["rw"] / 2)
                f = 1 - (d - p["r"]) / ramp_len
                best = np.where(on, np.maximum(best, p["h"] * f), best)
    return best


class Ground:
    """Ground height of an arena: plateaus / ramps (Biomes.heightAt, what the
    client's ArenaHeight places things on) and the terrain relief bumps."""

    def __init__(self, ar):
        self.pl = ar.get("plateaus") or []
        rel = ar.get("relief") or []
        self.rel = np.array([(b["x"], b["z"], b["y"], b["r"]) for b in rel], float).reshape(-1, 4)
        self.kd = cKDTree(self.rel[:, :2]) if len(self.rel) else None

    def at(self, X, Z):
        g = height_at(self.pl, X, Z)
        if self.kd is not None and len(X):
            cx, cz = (X.max() + X.min()) / 2, (Z.max() + Z.min()) / 2
            ext = math.hypot(X.max() - X.min(), Z.max() - Z.min()) / 2
            for j in self.kd.query_ball_point((cx, cz), 10.0 + ext):
                x, z, y, r = self.rel[j]
                d2 = (X - x) ** 2 + (Z - z) ** 2
                g = np.where(d2 < r * r, np.maximum(g, y + np.sqrt(np.maximum(r * r - d2, 0))), g)
        return g


def check_ground(scene):
    """Per placed object. Streamed micro decor (GroundMeshes, GroundScatter) is
    summarised per map and kind (count + worst case) so it cannot drown the
    landmarks / props / objectives."""
    t0 = time.time()
    stats: dict = {}
    gates: dict = {}  # the Rind Gate stress spots (every plateau centre), summarised over the maps
    for ar in scene.get("arenas", []):
        ground = Ground(ar)
        agg: dict = {}
        for o in ar["objects"]:
            geos = [g for g in (part_geo(p) for p in o["parts"]) if g is not None]
            if not geos:
                continue
            V = np.concatenate([g.V for g in geos])
            gy = ground.at(V[:, 0], V[:, 2])
            above = V[:, 1] - gy
            height = float(V[:, 1].max() - V[:, 1].min())
            clearance = float(above.min())  # > 0: nothing touches the ground
            under = float(np.clip((gy - V[:, 1]).max(), 0, None))  # deepest point below the ground
            kind = o["kind"]
            st = stats.setdefault(kind, [0, 0, 0])
            st[0] += 1
            where = o.get("where") or o.get("name") or ""
            subj = f"{ar['map']}: {o['mesh']}" + (f" @{where}" if where else "") + f" ({o['x']:.0f},{o['z']:.0f})"
            sc = ("ground", ar["map"], o)
            micro = kind in ("ground", "scatter")
            res = []
            lim_f = TH["ground_float"] + 0.02 * height
            if clearance > lim_f:
                res.append(("floating above the ground", clearance, lim_f, f"lowest point {clearance:.2f} studs above the ground under it"))
            # the part model the mesh dresses (MeshDress places the mesh on its bottom)
            plo = None
            if o.get("partModel"):
                pv = [g for g in (part_geo(p) for p in o["partModel"]) if g is not None]
                if pv:
                    plo = float(min(g.V[:, 1].min() for g in pv))
            gc = float(ground.at(np.array([float(o["x"])]), np.array([float(o["z"])]))[0])
            if plo is not None and gc - plo > TH["ground_buried_abs"] and kind != "landmark":
                res.append(("placed below the ground (server part model too)", gc - plo, TH["ground_buried_abs"],
                            f"ground {gc:.2f} at its centre, part model bottom {plo:.2f}, mesh bottom {float(V[:, 1].min()):.2f}"))
            else:
                lim_b = max(TH["ground_buried_abs"], TH["ground_buried_rel"] * height)
                if under > lim_b:
                    det = f"{under:.2f} of {height:.2f} studs below the ground (ground {float(gy.max()):.2f})"
                    if plo is not None:
                        det += f"; part model bottom {plo:.2f}, mesh bottom {float(V[:, 1].min()):.2f}"
                    res.append(("buried in the ground", under, lim_b, det))
            for prob, val, lim, det in res:
                st[1 if prob.startswith("floating") else 2] += 1
                if str(o.get("where", "")).startswith("plateau"):
                    a = gates.setdefault((o["mesh"], prob), [0, None])
                    a[0] += 1
                    if a[1] is None or val / lim > a[1][1] / a[1][2]:
                        a[1] = (subj, val, lim, det, sc, kind)
                elif micro:
                    key = (o["mesh"], prob)
                    a = agg.setdefault(key, [0, None])
                    a[0] += 1
                    if a[1] is None or val / lim > a[1][1] / a[1][2]:
                        a[1] = (subj, val, lim, det, sc, kind)
                else:
                    finding("ground", subj, kind, prob, val, lim, det, scene=sc, unit="studs")
        for (mesh, prob), (n, (subj, val, lim, det, sc, kind)) in sorted(agg.items()):
            finding("ground", f"{ar['map']}: {mesh} x{n}", kind, prob, val, lim, f"{n} placed items; worst {subj.split(': ', 1)[1]}: {det}",
                        scene=sc, unit="studs")
    for (mesh, prob), (n, (subj, val, lim, det, sc, kind)) in sorted(gates.items()):
        finding("ground", f"{mesh} opened on a plateau x{n} (stress spots)", kind, prob, val, lim,
                f"RunDirector opens the Rind Gate at the storm's last circle; ArenaBuilder.buildPortal builds it at Y = 0, "
                f"so on a plateau it is under the ground. Worst {subj}: {det}", scene=sc, unit="studs")
    return time.time() - t0, stats


# --------------------------------------------------------------------------- 4. anim

HERO_PARENT = {"head": "body", "earL": "head", "earR": "head", "trunk": "head", "trunk2": "trunk", "trunk3": "trunk2",
               "tail": "body", "legFL": "body", "legFR": "body", "legBL": "body", "legBR": "body", "body": None}


def adjacent(parent, a, b):
    return parent.get(a) == b or parent.get(b) == a or a == b


def pair_pen(groups, parent, tol, n=260):
    """{(a, b): (frac of a inside b, max depth)} for non-adjacent groups with overlapping bounds."""
    out = {}
    keys = sorted(groups)
    for a in keys:
        ga = groups[a]
        lo_a = np.min([g.lo for g in ga], 0)
        hi_a = np.max([g.hi for g in ga], 0)
        P = np.concatenate([g.samples() for g in ga])
        if len(P) > n:
            P = P[np.linspace(0, len(P) - 1, n).astype(int)]
        for b in keys:
            if adjacent(parent, a, b):
                continue
            gb = groups[b]
            lo_b = np.min([g.lo for g in gb], 0)
            hi_b = np.max([g.hi for g in gb], 0)
            if np.any(hi_a < lo_b) or np.any(hi_b < lo_a):
                out[(a, b)] = (0.0, 0.0)
                continue
            ins, depth = inside_depth(P, gb, tol)
            out[(a, b)] = (float(ins.mean()), float(depth[ins].max()) if ins.any() else 0.0)
    return out


def _size(gs):
    lo = np.min([g.lo for g in gs], 0)
    hi = np.max([g.hi for g in gs], 0)
    return float(np.linalg.norm(hi - lo))


def check_anim(scene):
    t0 = time.time()
    n_frames = 0
    # heroes: BotAnimator poses of the mesh look
    for rec in scene.get("heroes", []):
        if not rec.get("poses"):
            continue
        s = float(rec.get("scale") or 1)
        tol = 0.04 * s
        subj = f"{rec['class']} (Herd Suit)"
        idx = [i for i, p in enumerate(rec["parts"]) if p.get("set") != "parts" and p.get("bone")
               and p.get("cond") in (None, "calm")]

        def groups_for(cfs):
            gr: dict = {}
            for i in idx:
                cf = rec["parts"][i]["cf"] if cfs is None else cfs[i]
                if not cf:
                    continue
                g = part_geo(rec["parts"][i], cf=cf)
                if g is not None:
                    gr.setdefault(rec["parts"][i]["bone"], []).append(g)
            return gr

        rest_g = groups_for(None)
        rest = pair_pen(rest_g, HERO_PARENT, tol)
        sizes = {k: _size(v) for k, v in rest_g.items()}
        worst_pen: dict = {}
        worst_ground = None
        for pose in rec["poses"]:
            n_frames += 1
            gr = groups_for(pose["cfs"])
            low, lowp = min((float(g.V[:, 1].min()), k) for k, gs in gr.items() for g in gs)
            if -low > TH["pose_ground"] * s and (worst_ground is None or low < worst_ground[0]):
                worst_ground = (low, pose["name"], lowp)
            pp = pair_pen(gr, HERO_PARENT, tol)
            for k, (fr, d) in pp.items():
                fr0, d0 = rest.get(k, (0.0, 0.0))
                lim = TH["pose_pen_rel"] * min(sizes.get(k[0], 1), sizes.get(k[1], 1))
                if fr - fr0 > TH["pose_pen_frac"] and d - d0 > lim:
                    w = worst_pen.get(k)
                    if w is None or d - d0 > w[0]:
                        worst_pen[k] = (d - d0, fr - fr0, pose["name"], lim)
        if worst_ground:
            lo, pname, lowp = worst_ground
            finding("anim", subj, f"{lowp} ({pname})", "part through the ground", -lo, TH["pose_ground"] * s,
                    f"bone {lowp} {-lo:.2f} studs below the floor in '{pname}'", scene=("hero_pose", subj, pname, lowp), unit="studs")
        for (a, b), (dd, df, pname, lim) in worst_pen.items():
            finding("anim", subj, f"{a} through {b}", "pieces pass through each other", dd, lim,
                    f"'{pname}': {df:.0%} more of {a} inside {b}, {dd:.2f} studs deeper than at rest",
                    scene=("hero_pose", subj, pname, a), unit="studs")
    # bosses: BossAnim clips
    for rec in scene.get("bosses", []):
        meta = piece_meta(rec["mesh"]) if rec["mesh"] in MESH_INFO else {}
        parent = {pn: parent_of(meta, pn) for pn in meta}
        r = float(rec["radius"])
        frames = rec["frames"]
        pieces = rec["pieces"]
        base = [i for i, pc in enumerate(pieces) if pc.get("cond") is None]
        angry = [i for i, pc in enumerate(pieces) if pc.get("cond") in (None, "angry")]
        subj = f"boss {rec['id']}"
        SCENES_DATA[subj] = rec

        def groups_for(fr, use):
            gr: dict = {}
            for i in use:
                pc = pieces[i]
                g = part_geo({"shape": "Mesh", "mesh": rec["mesh"], "piece": pc["piece"], "size": pc["size"]}, cf=fr["cfs"][i])
                if g is not None:
                    gr.setdefault(pc["piece"], []).append(g)
            return gr

        rest_fr = next((f for f in frames if f["phase"] == "rest"), frames[0])
        rest_g = groups_for(rest_fr, base)
        height = max(float(g.hi[1]) for gs in rest_g.values() for g in gs)
        tol = 0.012 * height
        rest = pair_pen(rest_g, parent, tol)
        sizes = {k: _size(v) for k, v in rest_g.items()}
        worst_pen = {}
        worst_ground = None
        for fr in frames:
            if fr["phase"] == "rest":
                continue
            n_frames += 1
            gr = groups_for(fr, angry)
            low, lowp = min((float(g.V[:, 1].min()), k) for k, gs in gr.items() for g in gs)
            lim_g = max(0.3, 0.06 * height)
            label = f"{fr['clip']} {fr['phase']} {fr['t']:.2f}"
            if -low > lim_g and (worst_ground is None or low < worst_ground[0]):
                worst_ground = (low, label, lim_g, fr, lowp)
            moving = {pieces[i]["piece"] for i in angry if fr["cfs"][i] != rest_fr["cfs"][i]}
            sub = {k: v for k, v in gr.items()}
            pp = pair_pen(sub, parent, tol) if moving else {}
            for k, (f1, d1) in pp.items():
                if k[0] not in moving and k[1] not in moving:
                    continue
                f0, d0 = rest.get(k, (0.0, 0.0))
                lim = TH["pose_pen_rel"] * min(sizes.get(k[0], 1), sizes.get(k[1], 1))
                if f1 - f0 > TH["pose_pen_frac"] and d1 - d0 > lim:
                    w = worst_pen.get(k)
                    if w is None or d1 - d0 > w[0]:
                        worst_pen[k] = (d1 - d0, f1 - f0, label, lim, fr)
        if worst_ground:
            lo, label, lim_g, fr, lowp = worst_ground
            finding("anim", subj, f"{lowp} ({label})", "piece through the ground", -lo, lim_g,
                    f"{lowp} {-lo:.2f} studs below the floor ({label})", scene=("boss_pose", subj, fr, lowp), unit="studs")
        for (a, b), (dd, df, label, lim, fr) in worst_pen.items():
            finding("anim", subj, f"{a} through {b}", "pieces pass through each other", dd, lim,
                    f"{label}: {df:.0%} more of {a} inside {b}, {dd:.2f} studs deeper than at rest",
                    scene=("boss_pose", subj, fr, a), unit="studs")
    return time.time() - t0, n_frames


# --------------------------------------------------------------------------- 5. render

def render(geos, highlight, size=180, yaw=35.0, pitch=24.0, ground=None, title=""):
    """Tiny flat-shaded painter's renderer: geos [(Geo, hot)], ground = (plateaus, cx, cz, half)."""
    img = Image.new("RGB", (size, size), (236, 238, 242))
    tris, cols = [], []
    for g, hot in geos:
        tris.append(g.tris())
        c = np.array((230, 40, 40) if hot else g.color, float)
        cols.append(np.repeat(c[None], len(g.F), 0))
    if ground is not None:
        gobj, cx, cz, half, y0 = ground
        n = 14
        xs = np.linspace(cx - half, cx + half, n + 1)
        zs = np.linspace(cz - half, cz + half, n + 1)
        X, Z = np.meshgrid(xs, zs, indexing="ij")
        Y = gobj.at(X.ravel(), Z.ravel()).reshape(X.shape) if gobj is not None else np.zeros_like(X)
        q = []
        for i in range(n):
            for j in range(n):
                a = (X[i, j], Y[i, j], Z[i, j])
                b = (X[i + 1, j], Y[i + 1, j], Z[i + 1, j])
                c = (X[i + 1, j + 1], Y[i + 1, j + 1], Z[i + 1, j + 1])
                d = (X[i, j + 1], Y[i, j + 1], Z[i, j + 1])
                q += [(a, b, c), (a, c, d)]
        q = np.array(q, float)
        tris.append(q)
        cols.append(np.repeat(np.array([[120, 168, 96]], float), len(q), 0))
    if not tris:
        return img
    T = np.concatenate(tris)
    C = np.concatenate(cols)
    cy, sy = math.cos(math.radians(yaw)), math.sin(math.radians(yaw))
    cp, sp = math.cos(math.radians(pitch)), math.sin(math.radians(pitch))
    Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    Rx = np.array([[1, 0, 0], [0, cp, -sp], [0, sp, cp]])
    M = Rx @ Ry
    focus = np.concatenate([g.V for g, _ in geos]) if geos else T.reshape(-1, 3)
    c0 = (focus.max(0) + focus.min(0)) / 2
    Tv = (T - c0) @ M.T
    fv = (focus - c0) @ M.T
    ext = max(float(np.abs(fv[:, :2]).max()), 1e-3) * 1.15
    n = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0])
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
    light = np.array([0.4, 0.8, -0.45])
    light /= np.linalg.norm(light)
    shade = 0.45 + 0.55 * np.abs(n @ light)
    order = np.argsort(Tv[:, :, 2].mean(1))[::-1]
    d = ImageDraw.Draw(img)
    half = size / 2
    for k in order:
        pts = [(half + x / ext * half, half - y / ext * half) for x, y, _ in Tv[k]]
        c = tuple(int(v) for v in np.clip(C[k] * shade[k], 0, 255))
        d.polygon(pts, fill=c)
    if title:
        d.rectangle((0, size - 26, size, size), fill=(30, 32, 40))
        for li, line in enumerate(title.split("\n")[:2]):
            d.text((3, size - 25 + li * 12), line[:34], fill=(255, 255, 255))
    return img


def scene_geos(f):
    sc = SCENES.get(f["id"])
    if sc is None:
        return None
    kind = sc[0]
    if kind == "mesh":
        _, name, hot = sc
        out = []
        meta = piece_meta(name)
        for pn, (V, F, _, _) in glb(name).items():
            cond = meta.get(pn, {}).get("cond")
            if cond not in (None, "calm") and pn not in hot:
                continue
            col = tuple(meta.get(pn, {}).get("color") or (200, 200, 200))
            out.append((Geo(V, F, pn, col), pn in hot))
        return out, None
    if kind == "assembly":
        _, subj, view, key = sc
        rec = SCENES_DATA[subj]
        out = []
        for p in rec["parts"]:
            if view == "mesh" and (p.get("set") == "parts" or (p.get("mesh") == "hero_elephant" and p.get("cond") not in (None, "calm"))):
                continue
            if view == "parts" and p.get("set") == "mesh":
                continue
            g = part_geo(p)
            if g is not None:
                g.color = (200, 196, 205) if p.get("set") != "mesh" else (150, 150, 165)
                out.append((g, item_key(p) == key and not (view == "avatar" and p.get("g") == "avatar")))
        return out, None
    if kind == "ground":
        _, mapid, o = sc
        out = [(part_geo(p), True) for p in o["parts"]]
        out = [(g, h) for g, h in out if g is not None]
        ar = next(a for a in SCENE["arenas"] if a["map"] == mapid)
        V = np.concatenate([g.V for g, _ in out])
        half = float(max(V.max(0)[[0, 2]] - V.min(0)[[0, 2]])) * 0.9 + 2
        return out, (Ground(ar), float(o["x"]), float(o["z"]), half, 0)
    if kind == "hero_pose":
        _, subj, pname, hot = sc
        rec = SCENES_DATA[subj.replace(" (Herd Suit)", "") + " (Herd Suit)"] if subj in SCENES_DATA else None
        if rec is None:
            return None
        pose = next(p for p in rec["poses"] if p["name"] == pname)
        out = []
        for i, p in enumerate(rec["parts"]):
            cf = pose["cfs"][i]
            if not cf or p.get("set") == "parts" or p.get("cond") not in (None, "calm"):
                continue
            g = part_geo(p, cf=cf)
            if g is not None:
                g.color = (150, 150, 165)
                out.append((g, hot is None or p.get("bone") == hot))
        return out, (None, 0.0, 0.0, 6.0, 0)
    if kind == "boss_pose":
        _, subj, fr, hot = sc
        rec = SCENES_DATA[subj]
        out = []
        for i, pc in enumerate(rec["pieces"]):
            if pc.get("cond") not in (None, "angry"):
                continue
            g = part_geo({"shape": "Mesh", "mesh": rec["mesh"], "piece": pc["piece"], "size": pc["size"]}, cf=fr["cfs"][i])
            if g is not None:
                g.color = (160, 150, 170)
                out.append((g, hot is None or pc["piece"] == hot))
        return out, (None, 0.0, 0.0, float(rec["radius"]) * 2, 0)
    return None


def sheet(fs, path, cols=3, tile=180, title=""):
    tiles = []
    for f in fs:
        sg = scene_geos(f)
        if not sg:
            continue
        geos, ground = sg
        if not geos:
            continue
        tiles.append(render(geos, None, tile, ground=ground,
                            title=f"{f['subject']}\n{f['item']}: {f['value']:.2f}/{f['limit']:.2f}"))
    if not tiles:
        return False
    rows = (len(tiles) + cols - 1) // cols
    img = Image.new("RGB", (cols * tile, rows * tile + 16), (20, 22, 28))
    ImageDraw.Draw(img).text((4, 2), title, fill=(255, 255, 255))
    for i, t in enumerate(tiles):
        img.paste(t, ((i % cols) * tile, 16 + (i // cols) * tile))
    img = img.quantize(colors=48, method=Image.Quantize.MEDIANCUT)
    img.save(path, optimize=True)
    return True


# --------------------------------------------------------------------------- report

SCENE: dict = {}


def write_report(path, timings, counts, meta):
    by = {}
    for f in FINDINGS:
        by.setdefault(f["check"], []).append(f)
    L = []
    L.append("# Visual QA: clipping, floating and grounding")
    L.append("")
    L.append("_Generated by `scripts/visual-qa.py` (scene export: `scripts/visual-qa.luau`). Do not edit by hand; re-run it._")
    L.append("")
    L.append("Re-run after every iteration: `python3 scripts/visual-qa.py` (about "
             f"{sum(timings.values()):.0f} s). `scripts/check.sh` runs it warning-only into `build/visual-qa/`.")
    L.append("")
    L.append("## Summary")
    L.append("")
    L.append("| Check | What was measured | Findings | Errors (score >= 2) | Time |")
    L.append("|---|---|---|---|---|")
    for chk, what in (("meshes", meta.get("meshes", "")), ("heroes", meta.get("heroes", "")), ("ground", meta.get("ground", "")),
                      ("anim", meta.get("anim", ""))):
        fs = by.get(chk, [])
        L.append(f"| {chk} | {what} | {len(fs)} | {sum(1 for f in fs if f['severity'] == 'error')} | {timings.get(chk, 0):.1f} s |")
    L.append("")
    L.append("Score = measured value / limit (1 = at the limit). Sheets: " + ", ".join(f"`{s}`" for s in meta.get("sheets", [])) + ".")
    L.append("")
    worst = sorted(FINDINGS, key=lambda f: -f["score"])[:10]
    L.append("## Worst offenders")
    L.append("")
    L.append("| # | Check | Subject | Item | Problem | Score | Detail |")
    L.append("|---|---|---|---|---|---|---|")
    for i, f in enumerate(worst, 1):
        L.append(f"| {i} | {f['check']} | {f['subject']} | {f['item']} | {f['kind']} | {f['score']:.1f} | {f['detail']} |")
    L.append("")
    L.append("## Thresholds")
    L.append("")
    L.append("| Key | Value |")
    L.append("|---|---|")
    for k, v in TH.items():
        L.append(f"| `{k}` | {v} |")
    L.append("")
    for note in meta.get("notes", []):
        L.append(f"- {note}")
    if meta.get("notes"):
        L.append("")
    for chk in ("meshes", "heroes", "ground", "anim"):
        fs = sorted(by.get(chk, []), key=lambda f: -f["score"])
        L.append(f"## {chk} ({len(fs)})")
        L.append("")
        if not fs:
            L.append("No findings.")
            L.append("")
            continue
        L.append("| Sev | Subject | Item | Problem | Value | Limit | Detail |")
        L.append("|---|---|---|---|---|---|---|")
        for f in fs[:120]:
            L.append(f"| {f['severity']} | {f['subject']} | {f['item']} | {f['kind']} | {f['value']:.2f} | {f['limit']:.2f} | {f['detail']} |")
        if len(fs) > 120:
            L.append(f"| | ... {len(fs) - 120} more | | | | | |")
        L.append("")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as fh:
        fh.write("\n".join(L))


def export_scene(path, only=None):
    lune = shutil.which("lune") or (os.path.join(ROOT, ".tools", "bin", "lune") if os.path.exists(os.path.join(ROOT, ".tools", "bin", "lune")) else None)
    if not lune:
        return None, "lune not found: assembled hero, ground and animation checks skipped"
    cmd = [lune, "run", "scripts/visual-qa.luau", path] + ([only] if only else [])
    r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(path):
        return None, "scene export failed: " + (r.stderr or r.stdout)[-400:]
    return json.load(open(path)), None


def main():
    global SCENE
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--only", default="meshes,heroes,ground,anim")
    ap.add_argument("--scene", help="use an exported scene JSON instead of running Lune")
    ap.add_argument("--out-dir", help="write the report and sheets here (default docs/qa + assets/previews)")
    ap.add_argument("--meshes", help="comma list of mesh names (mesh check)")
    ap.add_argument("--no-sheets", action="store_true")
    ap.add_argument("--strict", action="store_true", help="exit 1 when there are errors")
    args = ap.parse_args()
    only = set(args.only.split(","))
    t_all = time.time()
    if args.out_dir:
        report = os.path.join(args.out_dir, "visual-qa.md")
        sheet_dir = args.out_dir
    else:
        report = os.path.join(ROOT, "docs", "qa", "visual-qa.md")
        sheet_dir = os.path.join(ROOT, "assets", "previews")
    os.makedirs(sheet_dir, exist_ok=True)
    timings, meta = {}, {"notes": []}
    scene = None
    if only & {"heroes", "ground", "anim"}:
        if args.scene:
            scene = json.load(open(args.scene))
        else:
            tmp = os.path.join(ROOT, "build", "visual-qa", "scene.json")
            os.makedirs(os.path.dirname(tmp), exist_ok=True)
            t = time.time()
            scene, err = export_scene(tmp)
            timings["export"] = time.time() - t
            if err:
                meta["notes"].append(err)
                print("visual-qa: " + err)
        SCENE = scene or {}
        for n in (scene or {}).get("notes", []):
            meta["notes"].append("export: " + n)
    if "meshes" in only:
        names = args.meshes.split(",") if args.meshes else sorted(k for k in MESH_INFO if os.path.exists(os.path.join(MESH_DIR, k + ".glb")))
        # a mesh superseded by a fixed "<name>_v2" revision (the runtime uses the
        # revision once uploaded, MeshModels.resolve) is not reviewed again
        old = [n for n in names if n + "_v2" in MESH_INFO and not args.meshes]
        if old:
            names = [n for n in names if n not in old]
            meta["notes"].append("meshes superseded by a _v2 revision (not reviewed): " + ", ".join(old))
        timings["meshes"] = check_meshes(names)
        meta["meshes"] = f"{len(names)} glb models, every piece and closed shell"
        print(f"visual-qa: meshes  {len(names)} models in {timings['meshes']:.1f} s")
    if scene and "heroes" in only:
        timings["heroes"], rows = check_heroes(scene)
        meta["heroes"] = (f"{len(scene.get('heroes', []))} Herd Suits (mesh + Classic look, incl. Ascension looks and skin accessories), "
                          f"{len(scene.get('avatars', []))} class x skin avatars")
        print(f"visual-qa: heroes  {len(rows)} looks in {timings['heroes']:.1f} s")
    if scene and "ground" in only:
        timings["ground"], stats = check_ground(scene)
        meta["ground"] = f"{len(scene.get('arenas', []))} maps: " + ", ".join(f"{v[0]} {k}" for k, v in sorted(stats.items()))
        print(f"visual-qa: ground  {sum(v[0] for v in stats.values())} objects in {timings['ground']:.1f} s")
    if scene and "anim" in only:
        timings["anim"], nf = check_anim(scene)
        meta["anim"] = f"{nf} posed frames (hero BotAnimator poses, BossAnim clip keys)"
        print(f"visual-qa: anim    {nf} frames in {timings['anim']:.1f} s")
    meta["sheets"] = []
    if not args.no_sheets:
        for chk in ("meshes", "heroes", "ground", "anim"):
            fs = sorted((f for f in FINDINGS if f["check"] == chk), key=lambda f: -f["score"])
            # one tile per subject (the worst finding of each)
            seen, pick = set(), []
            for f in fs:
                if f["subject"] not in seen:
                    seen.add(f["subject"])
                    pick.append(f)
                if len(pick) >= 6:
                    break
            path = os.path.join(sheet_dir, f"qa_{chk}.png")
            if pick and sheet(pick, path, title=f"Visual QA {chk}: worst offenders (red = offending item)"):
                meta["sheets"].append(os.path.relpath(path, ROOT))
            elif os.path.exists(path) and not pick:
                os.remove(path)
    write_report(report, timings, None, meta)
    n_err = sum(1 for f in FINDINGS if f["severity"] == "error")
    print(f"visual-qa: {len(FINDINGS)} findings ({n_err} errors) in {time.time() - t_all:.0f} s -> {os.path.relpath(report, ROOT)}")
    for f in sorted(FINDINGS, key=lambda f: -f["score"])[:5]:
        print(f"  {f['score']:5.1f}  {f['check']:6} {f['subject']} | {f['item']} | {f['kind']} | {f['detail']}")
    return 1 if (args.strict and n_err) else 0


if __name__ == "__main__":
    sys.exit(main())

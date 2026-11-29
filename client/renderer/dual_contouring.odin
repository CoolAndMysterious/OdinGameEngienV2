package renderer

import "core:c"
import "core:math"
import rl "vendor:raylib"

// -----------------------------------------------------------------------------
// Dual Contouring
//
// Usage:
//
//     mesh, ok := dc_generate_mesh(density[:], {64, 64, 64})
//     if ok {
//         model := rl.LoadModelFromMesh(mesh)
//         // rl.DrawModel(model, {0,0,0}, 1, rl.WHITE)
//         // later: rl.UnloadModel(model)   (this also frees the mesh)
//     }
//
// Density convention:
//   density[x + y*nx + z*nx*ny]
//   value >  iso  -> solid
//   value <= iso  -> empty
//   (the surface is where the field crosses `iso`)
//
// `dims` is the number of SAMPLES per axis. The grid has (dims-1) cells per axis.
// One mesh vertex is generated per cell that the surface passes through.
//
// The returned mesh is non-indexed (raylib indices are u16, which would limit
// you to 65k vertices), already uploaded to the GPU, and normals point outward.
// -----------------------------------------------------------------------------

DC_QEF_THRESHOLD :: 0.1 // eigenvalues below this are ignored when solving (keeps vertices stable on flat/edge features)

@(private = "file")
DC_Field :: struct {
    data:       []f32,
    nx, ny, nz: int,
}

// corner i: bit0 = x, bit1 = y, bit2 = z
@(private = "file")
DC_CORNERS := [8][3]int{
    {0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {1, 1, 0},
    {0, 0, 1}, {1, 0, 1}, {0, 1, 1}, {1, 1, 1},
}

@(private = "file")
DC_EDGES := [12][2]int{
    {0, 1}, {2, 3}, {4, 5}, {6, 7}, // along x
    {0, 2}, {1, 3}, {4, 6}, {5, 7}, // along y
    {0, 4}, {1, 5}, {2, 6}, {3, 7}, // along z
}

// -----------------------------------------------------------------------------
// Public API
// -----------------------------------------------------------------------------

dc_generate_mesh :: proc(
    density:   []f32,
    dims:      [3]int,
    iso:       f32 = 0.0,
    cell_size: f32 = 1.0,
    origin:    [3]f32 = {0, 0, 0},
) -> (mesh: rl.Mesh, ok: bool) {
    if dims.x < 2 || dims.y < 2 || dims.z < 2 do return {}, false
    if len(density) != dims.x * dims.y * dims.z do return {}, false

    // Shift so that "solid" is always value > 0 and the surface is at 0.
    shifted := make([]f32, len(density))
    defer delete(shifted)
    for v, i in density do shifted[i] = v - iso

    f := DC_Field{data = shifted, nx = dims.x, ny = dims.y, nz = dims.z}

    ncx, ncy, ncz := dims.x - 1, dims.y - 1, dims.z - 1

    cell_vertex := make([]i32, ncx * ncy * ncz)
    defer delete(cell_vertex)
    for &c in cell_vertex do c = -1

    positions: [dynamic][3]f32
    normals:   [dynamic][3]f32
    indices:   [dynamic]u32
    defer delete(positions)
    defer delete(normals)
    defer delete(indices)

    // ---- 1. one vertex per cell that contains a sign change -----------------
    for z in 0 ..< ncz {
        for y in 0 ..< ncy {
            for x in 0 ..< ncx {
                pos, nrm, has := dc_solve_cell(&f, x, y, z)
                if !has do continue

                cell_vertex[x + y * ncx + z * ncx * ncy] = i32(len(positions))
                append(&positions, (([3]f32{f32(x), f32(y), f32(z)} + pos) * cell_size) + origin)
                append(&normals, nrm)
            }
        }
    }

    // ---- 2. one quad per grid edge that has a sign change -------------------
    cdims := [3]int{ncx, ncy, ncz}

    for z in 0 ..< dims.z {
        for y in 0 ..< dims.y {
            for x in 0 ..< dims.x {
                p := [3]int{x, y, z}

                for axis in 0 ..< 3 {
                    u := (axis + 1) % 3
                    v := (axis + 2) % 3

                    // edge must lie along the grid and be surrounded by 4 cells
                    if p[axis] >= dims[axis] - 1 do continue
                    if p[u] < 1 || p[u] > dims[u] - 2 do continue
                    if p[v] < 1 || p[v] > dims[v] - 2 do continue

                    q := p
                    q[axis] += 1

                    solid_a := f.data[dc_index(&f, p.x, p.y, p.z)] > 0
                    solid_b := f.data[dc_index(&f, q.x, q.y, q.z)] > 0
                    if solid_a == solid_b do continue

                    // 4 cells around the edge, CCW when viewed from +axis
                    offs := [4][2]int{{-1, -1}, {0, -1}, {0, 0}, {-1, 0}}
                    quad: [4]i32
                    valid := true
                    for i in 0 ..< 4 {
                        c := p
                        c[u] += offs[i][0]
                        c[v] += offs[i][1]
                        quad[i] = cell_vertex[c.x + c.y * cdims.x + c.z * cdims.x * cdims.y]
                        if quad[i] < 0 do valid = false
                    }
                    if !valid do continue

                    if solid_a {
                        // surface normal faces +axis
                        append(&indices, u32(quad[0]), u32(quad[1]), u32(quad[2]))
                        append(&indices, u32(quad[0]), u32(quad[2]), u32(quad[3]))
                    } else {
                        // surface normal faces -axis
                        append(&indices, u32(quad[0]), u32(quad[2]), u32(quad[1]))
                        append(&indices, u32(quad[0]), u32(quad[3]), u32(quad[2]))
                    }
                }
            }
        }
    }

    if len(indices) == 0 do return {}, false

    // ---- 3. build the raylib mesh -------------------------------------------
    vcount := len(indices)

    mesh.vertexCount   = c.int(vcount)
    mesh.triangleCount = c.int(vcount / 3)
    mesh.vertices = cast([^]f32)rl.MemAlloc(c.uint(vcount * 3 * size_of(f32)))
    mesh.normals  = cast([^]f32)rl.MemAlloc(c.uint(vcount * 3 * size_of(f32)))

    for idx, i in indices {
        pv := positions[idx]
        nv := normals[idx]
        mesh.vertices[i * 3 + 0] = pv.x
        mesh.vertices[i * 3 + 1] = pv.y
        mesh.vertices[i * 3 + 2] = pv.z
        mesh.normals[i * 3 + 0]  = nv.x
        mesh.normals[i * 3 + 1]  = nv.y
        mesh.normals[i * 3 + 2]  = nv.z
    }

    rl.UploadMesh(&mesh, false)
    return mesh, true
}

// -----------------------------------------------------------------------------
// Per-cell vertex placement (QEF)
// Returns the vertex position in cell-local coordinates [0,1]^3 and an
// outward-facing normal.
// -----------------------------------------------------------------------------

@(private = "file")
dc_solve_cell :: proc(f: ^DC_Field, cx, cy, cz: int) -> (pos: [3]f32, normal: [3]f32, has: bool) {
    vals:  [8]f32
    grads: [8][3]f32
    mask := 0

    for i in 0 ..< 8 {
        o := DC_CORNERS[i]
        gx, gy, gz := cx + o.x, cy + o.y, cz + o.z
        vals[i]  = f.data[dc_index(f, gx, gy, gz)]
        grads[i] = dc_gradient(f, gx, gy, gz)
        if vals[i] > 0 do mask |= 1 << uint(i)
    }

    if mask == 0 || mask == 255 do return {}, {}, false

    pts:  [12][3]f32
    nrms: [12][3]f32
    n := 0
    mass: [3]f32

    for e in DC_EDGES {
        a, b := e[0], e[1]
        if (vals[a] > 0) == (vals[b] > 0) do continue

        t  := vals[a] / (vals[a] - vals[b])
        pa := [3]f32{f32(DC_CORNERS[a].x), f32(DC_CORNERS[a].y), f32(DC_CORNERS[a].z)}
        pb := [3]f32{f32(DC_CORNERS[b].x), f32(DC_CORNERS[b].y), f32(DC_CORNERS[b].z)}

        pts[n]  = pa + (pb - pa) * t
        nrms[n] = dc_normalize(grads[a] + (grads[b] - grads[a]) * t)
        mass   += pts[n]
        n += 1
    }

    mass /= f32(n)

    // Build  AtA * d = Atb  relative to the mass point
    ata: [3][3]f32
    atb: [3]f32
    nsum: [3]f32
    for i in 0 ..< n {
        nr := nrms[i]
        d  := nr.x * (pts[i].x - mass.x) + nr.y * (pts[i].y - mass.y) + nr.z * (pts[i].z - mass.z)
        for r in 0 ..< 3 {
            for c in 0 ..< 3 do ata[r][c] += nr[r] * nr[c]
            atb[r] += nr[r] * d
        }
        nsum += nr
    }

    // Pseudo-inverse through eigen decomposition
    vals_e, vecs := dc_jacobi_eigen(ata)
    d: [3]f32
    for k in 0 ..< 3 {
        if vals_e[k] < DC_QEF_THRESHOLD do continue
        ev := [3]f32{vecs[0][k], vecs[1][k], vecs[2][k]}
        proj := (ev.x * atb.x + ev.y * atb.y + ev.z * atb.z) / vals_e[k]
        d += ev * proj
    }

    pos = mass + d
    for i in 0 ..< 3 do pos[i] = clamp(pos[i], 0, 1)

    // Density is higher inside, so the outward normal is the negative gradient.
    normal = -dc_normalize(nsum)
    return pos, normal, true
}

// -----------------------------------------------------------------------------
// Helpers
// -----------------------------------------------------------------------------

@(private = "file")
dc_index :: #force_inline proc(f: ^DC_Field, x, y, z: int) -> int {
    return x + y * f.nx + z * f.nx * f.ny
}

// central-difference gradient of the density (clamped at the borders)
@(private = "file")
dc_gradient :: proc(f: ^DC_Field, x, y, z: int) -> [3]f32 {
    xm, xp := max(x - 1, 0), min(x + 1, f.nx - 1)
    ym, yp := max(y - 1, 0), min(y + 1, f.ny - 1)
    zm, zp := max(z - 1, 0), min(z + 1, f.nz - 1)
    return {
        f.data[dc_index(f, xp, y, z)] - f.data[dc_index(f, xm, y, z)],
        f.data[dc_index(f, x, yp, z)] - f.data[dc_index(f, x, ym, z)],
        f.data[dc_index(f, x, y, zp)] - f.data[dc_index(f, x, y, zm)],
    }
}

@(private = "file")
dc_normalize :: proc(v: [3]f32) -> [3]f32 {
    l := math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    if l < 1e-8 do return {0, 1, 0}
    return v / l
}

// Eigen decomposition of a symmetric 3x3 matrix (cyclic Jacobi).
// Eigenvectors are the COLUMNS of `vecs`.
@(private = "file")
dc_jacobi_eigen :: proc(m: [3][3]f32) -> (vals: [3]f32, vecs: [3][3]f32) {
    a := m
    v := [3][3]f32{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}

    for _ in 0 ..< 24 {
        p, q := 0, 1
        max_off := abs(a[0][1])
        if abs(a[0][2]) > max_off { p, q = 0, 2; max_off = abs(a[0][2]) }
        if abs(a[1][2]) > max_off { p, q = 1, 2; max_off = abs(a[1][2]) }
        if max_off < 1e-9 do break

        theta := (a[q][q] - a[p][p]) / (2 * a[p][q])
        t := 1.0 / (abs(theta) + math.sqrt(theta * theta + 1))
        if theta < 0 do t = -t
        c := 1.0 / math.sqrt(t * t + 1)
        s := t * c

        for k in 0 ..< 3 {
            akp, akq := a[k][p], a[k][q]
            a[k][p] = c * akp - s * akq
            a[k][q] = s * akp + c * akq
        }
        for k in 0 ..< 3 {
            apk, aqk := a[p][k], a[q][k]
            a[p][k] = c * apk - s * aqk
            a[q][k] = s * apk + c * aqk
        }
        for k in 0 ..< 3 {
            vkp, vkq := v[k][p], v[k][q]
            v[k][p] = c * vkp - s * vkq
            v[k][q] = s * vkp + c * vkq
        }
    }

    return {a[0][0], a[1][1], a[2][2]}, v
}

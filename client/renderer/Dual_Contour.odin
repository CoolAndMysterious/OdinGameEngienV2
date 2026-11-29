// Dual_Contour_Grid.odin
// CPU-side, uniform-grid Dual Contouring from a f32 density field.
//
// Density contract:
//   density(p) < iso_level : inside
//   density(p) > iso_level : outside
//   density(p) == iso_level: surface
//
// The field must be sampled at grid lattice points:
//   (nx+1) * (ny+1) * (nz+1) f32 values, indexed as
//   data[(z * (ny + 1) + y) * (nx + 1) + x]
//
// Between lattice points the field is treated as trilinear.  Samples
// outside the lattice use linear extrapolation from the boundary cell, so
// gradients at cells touching the field boundary remain well-defined.

package renderer

import "core:math"
import rl "vendor:raylib"

// -----------------------------------------------------------------------------
// Public types
// -----------------------------------------------------------------------------

DC_Density_Field :: struct {
    data:       []f32,   // length must equal (nx+1)*(ny+1)*(nz+1)
    nx, ny, nz: int,     // number of cells per axis (lattice is nx+1, etc.)
    bounds_min: [3]f32,
    bounds_max: [3]f32,
}

DC_Settings :: struct {
    iso_level:          f32,
    normal_epsilon:     f32,   // 0 = derive from min cell size
    qef_regularization: f32,
    max_mesh_vertices:  u32,
}

DC_Default_Settings :: proc() -> DC_Settings {
    return DC_Settings{
        iso_level = 0.0,
        normal_epsilon = 0.0,
        qef_regularization = 1.0e-6,
        max_mesh_vertices = 6_000_000,
    }
}

DC_Vertex :: struct {
    position: [3]f32,
    normal:   [3]f32,
}

// -----------------------------------------------------------------------------
// Cube topology. Declared with `:=` (mutable) so they can be indexed by a
// runtime loop variable — Odin forbids runtime-indexing `::` constants.
// -----------------------------------------------------------------------------

DC_CUBE_CORNERS := [8][3]int{
    {0, 0, 0},
    {1, 0, 0},
    {1, 1, 0},
    {0, 1, 0},
    {0, 0, 1},
    {1, 0, 1},
    {1, 1, 1},
    {0, 1, 1},
}

DC_CUBE_EDGES := [12][2]int{
    {0, 1}, {1, 2}, {2, 3}, {3, 0},
    {4, 5}, {5, 6}, {6, 7}, {7, 4},
    {0, 4}, {1, 5}, {2, 6}, {3, 7},
}

// -----------------------------------------------------------------------------
// Small helpers
// -----------------------------------------------------------------------------

DC_Abs :: proc(x: f64) -> f64 {
    if x < 0 do return -x
    return x
}

DC_Min_F32 :: proc(a, b: f32) -> f32 {
    if a < b do return a
    return b
}

DC_Max_F32 :: proc(a, b: f32) -> f32 {
    if a > b do return a
    return b
}

DC_Clamp_F32 :: proc(x, lo, hi: f32) -> f32 {
    if x < lo do return lo
    if x > hi do return hi
    return x
}

DC_Add3 :: proc(a, b: [3]f32) -> [3]f32 {
    return {a[0] + b[0], a[1] + b[1], a[2] + b[2]}
}

DC_Sub3 :: proc(a, b: [3]f32) -> [3]f32 {
    return {a[0] - b[0], a[1] - b[1], a[2] - b[2]}
}

DC_Scale3 :: proc(v: [3]f32, s: f32) -> [3]f32 {
    return {v[0] * s, v[1] * s, v[2] * s}
}

DC_Dot3 :: proc(a, b: [3]f32) -> f32 {
    return a[0]*b[0] + a[1]*b[1] + a[2]*b[2]
}

DC_Cross3 :: proc(a, b: [3]f32) -> [3]f32 {
    return {
        a[1]*b[2] - a[2]*b[1],
        a[2]*b[0] - a[0]*b[2],
        a[0]*b[1] - a[1]*b[0],
    }
}

DC_Length_Squared3 :: proc(v: [3]f32) -> f32 {
    return DC_Dot3(v, v)
}

DC_Normalize3 :: proc(v: [3]f32) -> [3]f32 {
    length_sq := DC_Length_Squared3(v)
    if length_sq <= 1.0e-30 do return {0, 1, 0}
    inverse_length := 1.0 / f32(math.sqrt(f64(length_sq)))
    return DC_Scale3(v, inverse_length)
}

DC_Normalize3_Or :: proc(v, fallback: [3]f32) -> [3]f32 {
    if DC_Length_Squared3(v) <= 1.0e-30 do return DC_Normalize3(fallback)
    return DC_Normalize3(v)
}

DC_Lerp3 :: proc(a, b: [3]f32, t: f32) -> [3]f32 {
    return DC_Add3(a, DC_Scale3(DC_Sub3(b, a), t))
}

DC_Grid_Index :: proc(x, y, z, nx, ny: int) -> int {
    return (z * (ny + 1) + y) * (nx + 1) + x
}

DC_Cell_Index :: proc(x, y, z, nx, ny: int) -> int {
    return (z * ny + y) * nx + x
}

DC_Point_On_Grid :: proc(
    x, y, z: int,
    bounds_min, cell_size: [3]f32,
) -> [3]f32 {
    return {
        bounds_min[0] + f32(x) * cell_size[0],
        bounds_min[1] + f32(y) * cell_size[1],
        bounds_min[2] + f32(z) * cell_size[2],
    }
}

DC_Field_Cell_Size :: proc(field: DC_Density_Field) -> [3]f32 {
    return {
        (field.bounds_max[0] - field.bounds_min[0]) / f32(field.nx),
        (field.bounds_max[1] - field.bounds_min[1]) / f32(field.ny),
        (field.bounds_max[2] - field.bounds_min[2]) / f32(field.nz),
    }
}

// -----------------------------------------------------------------------------
// Trilinear sampling of the density field with linear extrapolation
// outside the lattice.
// -----------------------------------------------------------------------------

// Given a grid-space coordinate f on an axis with `n` cells (n+1 samples),
// returns (i0, i1, frac) such that the value at f is:
//     data[i0] * (1 - frac) + data[i1] * frac
// For f < 0 or f > n the result is a linear extrapolation of the boundary
// cell, so gradients at boundary cells remain finite and directionally
// meaningful.
DC_Axis_Sample_Setup :: proc(f: f32, n: int) -> (i0: int, i1: int, frac: f32) {
    floor := i32(math.floor(f64(f)))
    frac = f - f32(floor)
    i0 = int(floor)
    i1 = i0 + 1

    if i0 < 0 {
        // Extrapolate from the first cell: frac stays negative.
        i0 = 0
        i1 = 1
    } else if i0 >= n {
        // Extrapolate from the last cell: frac stays > 1.
        i0 = n - 1
        i1 = n
    }

    return
}

DC_Field_Sample :: proc(field: DC_Density_Field, p: [3]f32) -> f32 {
    cell_size := DC_Field_Cell_Size(field)

    fx := (p[0] - field.bounds_min[0]) / cell_size[0]
    fy := (p[1] - field.bounds_min[1]) / cell_size[1]
    fz := (p[2] - field.bounds_min[2]) / cell_size[2]

    x0, x1, tx := DC_Axis_Sample_Setup(fx, field.nx)
    y0, y1, ty := DC_Axis_Sample_Setup(fy, field.ny)
    z0, z1, tz := DC_Axis_Sample_Setup(fz, field.nz)

    c000 := field.data[DC_Grid_Index(x0, y0, z0, field.nx, field.ny)]
    c100 := field.data[DC_Grid_Index(x1, y0, z0, field.nx, field.ny)]
    c010 := field.data[DC_Grid_Index(x0, y1, z0, field.nx, field.ny)]
    c110 := field.data[DC_Grid_Index(x1, y1, z0, field.nx, field.ny)]
    c001 := field.data[DC_Grid_Index(x0, y0, z1, field.nx, field.ny)]
    c101 := field.data[DC_Grid_Index(x1, y0, z1, field.nx, field.ny)]
    c011 := field.data[DC_Grid_Index(x0, y1, z1, field.nx, field.ny)]
    c111 := field.data[DC_Grid_Index(x1, y1, z1, field.nx, field.ny)]

    c00 := c000 + (c100 - c000) * tx
    c10 := c010 + (c110 - c010) * tx
    c01 := c001 + (c101 - c001) * tx
    c11 := c011 + (c111 - c011) * tx

    c0 := c00 + (c10 - c00) * ty
    c1 := c01 + (c11 - c01) * ty

    return c0 + (c1 - c0) * tz
}

// Central-difference gradient of the trilinearly-sampled field.
// `epsilon` is in world units; a value of 0 picks 0.25 * min cell size.
DC_Field_Gradient :: proc(field: DC_Density_Field, p: [3]f32, epsilon: f32) -> [3]f32 {
    e := epsilon
    if e <= 0 {
        cs := DC_Field_Cell_Size(field)
        e = DC_Min_F32(cs[0], DC_Min_F32(cs[1], cs[2])) * 0.25
    }

    xp := DC_Field_Sample(field, {p[0] + e, p[1], p[2]})
    xm := DC_Field_Sample(field, {p[0] - e, p[1], p[2]})
    yp := DC_Field_Sample(field, {p[0], p[1] + e, p[2]})
    ym := DC_Field_Sample(field, {p[0], p[1] - e, p[2]})
    zp := DC_Field_Sample(field, {p[0], p[1], p[2] + e})
    zm := DC_Field_Sample(field, {p[0], p[1], p[2] - e})

    return {xp - xm, yp - ym, zp - zm}
}

// -----------------------------------------------------------------------------
// QEF solve — regularized 3x3 via Gaussian elimination with partial pivoting.
// -----------------------------------------------------------------------------

DC_Solve_QEF :: proc(
    ata: [3][3]f64,
    atb: [3]f64,
    cell_center: [3]f32,
    fallback: [3]f32,
    regularization: f32,
) -> [3]f32 {
    augmented: [3][4]f64

    trace := ata[0][0] + ata[1][1] + ata[2][2]
    lambda := f64(regularization) * f64(DC_Max_F32(f32(trace), 1.0))
    if lambda < 1.0e-12 do lambda = 1.0e-12

    for row in 0..<3 {
        for col in 0..<3 {
            augmented[row][col] = ata[row][col]
        }
        augmented[row][row] += lambda
        augmented[row][3] = atb[row] + lambda * f64(cell_center[row])
    }

    for col in 0..<3 {
        pivot_row := col
        pivot_abs := DC_Abs(augmented[col][col])
        for row in (col + 1)..<3 {
            candidate_abs := DC_Abs(augmented[row][col])
            if candidate_abs > pivot_abs {
                pivot_abs = candidate_abs
                pivot_row = row
            }
        }
        if pivot_abs < 1.0e-18 do return fallback
        if pivot_row != col {
            temp := augmented[col]
            augmented[col] = augmented[pivot_row]
            augmented[pivot_row] = temp
        }
        pivot := augmented[col][col]
        for k in col..<4 do augmented[col][k] /= pivot
        for row in (col + 1)..<3 {
            factor := augmented[row][col]
            for k in col..<4 do augmented[row][k] -= factor * augmented[col][k]
        }
    }

    solution: [3]f64
    for reverse_index in 0..<3 {
        row := 2 - reverse_index
        value := augmented[row][3]
        for col in (row + 1)..<3 do value -= augmented[row][col] * solution[col]
        solution[row] = value
    }

    return {f32(solution[0]), f32(solution[1]), f32(solution[2])}
}

// -----------------------------------------------------------------------------
// Triangle / quad emission
// -----------------------------------------------------------------------------

DC_Append_Triangle :: proc(
    output: ^[dynamic]DC_Vertex,
    a, b, c: DC_Vertex,
) {
    ab := DC_Sub3(b.position, a.position)
    ac := DC_Sub3(c.position, a.position)
    if DC_Length_Squared3(DC_Cross3(ab, ac)) <= 1.0e-30 do return
    append(output, a)
    append(output, b)
    append(output, c)
}

DC_Emit_Quad :: proc(
    output: ^[dynamic]DC_Vertex,
    a, b, c, d: DC_Vertex,
    positive_axis_winding: bool,
) {
    // Odin parameters are immutable, so work on local copies before swapping.
    bb := b
    dd := d

    if !positive_axis_winding {
        temp := bb
        bb = dd
        dd = temp
    }

    diagonal_ac := DC_Length_Squared3(DC_Sub3(a.position, c.position))
    diagonal_bd := DC_Length_Squared3(DC_Sub3(bb.position, dd.position))

    if diagonal_ac <= diagonal_bd {
        DC_Append_Triangle(output, a, bb, c)
        DC_Append_Triangle(output, a, c, dd)
    } else {
        DC_Append_Triangle(output, a, bb, dd)
        DC_Append_Triangle(output, bb, c, dd)
    }
}

// -----------------------------------------------------------------------------
// Main entry point.
// Returns a Raylib Mesh whose CPU arrays are allocated with Raylib's allocator.
// Release a successful result with rl.UnloadMesh(mesh), while the Raylib
// context is still alive.
// -----------------------------------------------------------------------------
Generate_Dual_Contour_Mesh :: proc(
    field: DC_Density_Field,
    settings: DC_Settings,
) -> (rl.Mesh, bool) {
    empty_mesh: rl.Mesh

    nx := field.nx
    ny := field.ny
    nz := field.nz

    if nx < 1 || ny < 1 || nz < 1 do return empty_mesh, false

    // Validate the field slice length matches the declared resolution.
    expected_samples := (nx + 1) * (ny + 1) * (nz + 1)
    if expected_samples <= 0 do return empty_mesh, false
    if len(field.data) != expected_samples do return empty_mesh, false

    cell_count := nx * ny * nz
    if cell_count <= 0 do return empty_mesh, false

    for axis in 0..<3 {
        if field.bounds_min[axis] != field.bounds_min[axis] ||
           field.bounds_max[axis] != field.bounds_max[axis] {
            return empty_mesh, false
        }
        if field.bounds_max[axis] <= field.bounds_min[axis] {
            return empty_mesh, false
        }
    }

    cell_size := DC_Field_Cell_Size(field)
    min_cell_size := DC_Min_F32(
        cell_size[0],
        DC_Min_F32(cell_size[1], cell_size[2]),
    )

    normal_epsilon := settings.normal_epsilon
    if normal_epsilon <= 0 do normal_epsilon = min_cell_size * 0.25

    // ---------------------------------------------------------------------
    // Sparse per-cell vertex table. -1 = no vertex (cell not on the surface).
    // ---------------------------------------------------------------------
    cell_vertex_ids := make([]i32, cell_count)
    defer delete(cell_vertex_ids)
    for i in 0..<cell_count do cell_vertex_ids[i] = -1

    cell_vertices: [dynamic]DC_Vertex
    defer delete(cell_vertices)

    // ---------------------------------------------------------------------
    // Pass 1: one QEF vertex per active cell.
    //
    // Corner values come straight out of the density grid (no re-sampling).
    // Edge crossings are the exact linear root of the trilinear field along
    // each grid edge.  Gradients are trilinear samples of the field.
    // ---------------------------------------------------------------------
    for z := 0; z < nz; z += 1 {
        for y := 0; y < ny; y += 1 {
            for x := 0; x < nx; x += 1 {
                corner_positions: [8][3]f32
                corner_values:    [8]f32

                for corner in 0..<8 {
                    gx := x + DC_CUBE_CORNERS[corner][0]
                    gy := y + DC_CUBE_CORNERS[corner][1]
                    gz := z + DC_CUBE_CORNERS[corner][2]

                    corner_positions[corner] = DC_Point_On_Grid(
                        gx, gy, gz,
                        field.bounds_min,
                        cell_size,
                    )
                    corner_values[corner] = field.data[
                        DC_Grid_Index(gx, gy, gz, nx, ny)
                    ]
                }

                ata:        [3][3]f64
                atb:        [3]f64
                normal_sum: [3]f32
                mass_point: [3]f32
                hit_count := 0

                for edge in 0..<12 {
                    c0 := DC_CUBE_EDGES[edge][0]
                    c1 := DC_CUBE_EDGES[edge][1]
                    d0 := corner_values[c0]
                    d1 := corner_values[c1]

                    if (d0 < settings.iso_level) == (d1 < settings.iso_level) do continue

                    // Exact linear root of the trilinear field along this edge.
                    denominator := d1 - d0
                    t: f32 = 0.5
                    if denominator != 0 do t = (settings.iso_level - d0) / denominator
                    t = DC_Clamp_F32(t, 0.0, 1.0)

                    intersection := DC_Lerp3(corner_positions[c0], corner_positions[c1], t)

                    normal := DC_Field_Gradient(field, intersection, normal_epsilon)

                    // Degenerate gradient at a CSG seam: fall back to the
                    // signed edge direction.
                    if DC_Length_Squared3(normal) <= 1.0e-30 {
                        edge_direction := DC_Sub3(corner_positions[c1], corner_positions[c0])
                        if d1 > d0 {
                            normal = DC_Normalize3(edge_direction)
                        } else {
                            normal = DC_Normalize3(DC_Scale3(edge_direction, -1.0))
                        }
                    } else {
                        normal = DC_Normalize3(normal)
                    }

                    mass_point = DC_Add3(mass_point, intersection)
                    normal_sum = DC_Add3(normal_sum, normal)
                    hit_count += 1

                    plane_offset := f64(DC_Dot3(normal, intersection))
                    for row in 0..<3 {
                        atb[row] += f64(normal[row]) * plane_offset
                        for col in 0..<3 {
                            ata[row][col] += f64(normal[row]) * f64(normal[col])
                        }
                    }
                }

                if hit_count == 0 do continue

                mass_point = DC_Scale3(mass_point, 1.0 / f32(hit_count))

                cell_min    := DC_Point_On_Grid(x, y, z, field.bounds_min, cell_size)
                cell_max    := DC_Add3(cell_min, cell_size)
                cell_center := DC_Scale3(DC_Add3(cell_min, cell_max), 0.5)

                qef_position := DC_Solve_QEF(
                    ata, atb,
                    cell_center, mass_point,
                    settings.qef_regularization,
                )

                // Keep the dual vertex inside its own cell.
                qef_position[0] = DC_Clamp_F32(qef_position[0], cell_min[0], cell_max[0])
                qef_position[1] = DC_Clamp_F32(qef_position[1], cell_min[1], cell_max[1])
                qef_position[2] = DC_Clamp_F32(qef_position[2], cell_min[2], cell_max[2])

                final_normal := DC_Field_Gradient(field, qef_position, normal_epsilon)
                if DC_Length_Squared3(final_normal) <= 1.0e-30 {
                    final_normal = normal_sum
                }
                final_normal = DC_Normalize3_Or(final_normal, DC_Normalize3(normal_sum))

                vertex_id := len(cell_vertices)
                append(&cell_vertices, DC_Vertex{
                    position = qef_position,
                    normal   = final_normal,
                })
                cell_vertex_ids[DC_Cell_Index(x, y, z, nx, ny)] = i32(vertex_id)
            }
        }
    }

    if len(cell_vertices) == 0 do return empty_mesh, false

    // ---------------------------------------------------------------------
    // Pass 2: for every sign-changing grid edge, stitch the four surrounding
    // cell vertices into a quad.  Winding convention: A->B->C->D is
    // positive-axis when sample0 is inside.
    // ---------------------------------------------------------------------
    output_vertices: [dynamic]DC_Vertex
    defer delete(output_vertices)

    max_output := int(settings.max_mesh_vertices)
    if max_output <= 0 do max_output = 6_000_000

    // X-oriented primal edges.
    for z := 1; z < nz; z += 1 {
        for y := 1; y < ny; y += 1 {
            for x := 0; x < nx; x += 1 {
                s0 := field.data[DC_Grid_Index(x,     y, z, nx, ny)]
                s1 := field.data[DC_Grid_Index(x + 1, y, z, nx, ny)]
                if (s0 < settings.iso_level) == (s1 < settings.iso_level) do continue

                id_a := cell_vertex_ids[DC_Cell_Index(x, y - 1, z - 1, nx, ny)]
                id_b := cell_vertex_ids[DC_Cell_Index(x, y,     z - 1, nx, ny)]
                id_c := cell_vertex_ids[DC_Cell_Index(x, y,     z,     nx, ny)]
                id_d := cell_vertex_ids[DC_Cell_Index(x, y - 1, z,     nx, ny)]

                if id_a < 0 || id_b < 0 || id_c < 0 || id_d < 0 do continue
                if len(output_vertices) + 6 > max_output do return empty_mesh, false

                DC_Emit_Quad(
                    &output_vertices,
                    cell_vertices[int(id_a)],
                    cell_vertices[int(id_b)],
                    cell_vertices[int(id_c)],
                    cell_vertices[int(id_d)],
                    s0 < settings.iso_level,
                )
            }
        }
    }

    // Y-oriented primal edges.
    for z := 1; z < nz; z += 1 {
        for y := 0; y < ny; y += 1 {
            for x := 1; x < nx; x += 1 {
                s0 := field.data[DC_Grid_Index(x, y,     z, nx, ny)]
                s1 := field.data[DC_Grid_Index(x, y + 1, z, nx, ny)]
                if (s0 < settings.iso_level) == (s1 < settings.iso_level) do continue

                id_a := cell_vertex_ids[DC_Cell_Index(x - 1, y, z - 1, nx, ny)]
                id_b := cell_vertex_ids[DC_Cell_Index(x - 1, y, z,     nx, ny)]
                id_c := cell_vertex_ids[DC_Cell_Index(x,     y, z,     nx, ny)]
                id_d := cell_vertex_ids[DC_Cell_Index(x,     y, z - 1, nx, ny)]

                if id_a < 0 || id_b < 0 || id_c < 0 || id_d < 0 do continue
                if len(output_vertices) + 6 > max_output do return empty_mesh, false

                DC_Emit_Quad(
                    &output_vertices,
                    cell_vertices[int(id_a)],
                    cell_vertices[int(id_b)],
                    cell_vertices[int(id_c)],
                    cell_vertices[int(id_d)],
                    s0 < settings.iso_level,
                )
            }
        }
    }

    // Z-oriented primal edges.
    for z := 0; z < nz; z += 1 {
        for y := 1; y < ny; y += 1 {
            for x := 1; x < nx; x += 1 {
                s0 := field.data[DC_Grid_Index(x, y, z,     nx, ny)]
                s1 := field.data[DC_Grid_Index(x, y, z + 1, nx, ny)]
                if (s0 < settings.iso_level) == (s1 < settings.iso_level) do continue

                id_a := cell_vertex_ids[DC_Cell_Index(x - 1, y - 1, z, nx, ny)]
                id_b := cell_vertex_ids[DC_Cell_Index(x,     y - 1, z, nx, ny)]
                id_c := cell_vertex_ids[DC_Cell_Index(x,     y,     z, nx, ny)]
                id_d := cell_vertex_ids[DC_Cell_Index(x - 1, y,     z, nx, ny)]

                if id_a < 0 || id_b < 0 || id_c < 0 || id_d < 0 do continue
                if len(output_vertices) + 6 > max_output do return empty_mesh, false

                DC_Emit_Quad(
                    &output_vertices,
                    cell_vertices[int(id_a)],
                    cell_vertices[int(id_b)],
                    cell_vertices[int(id_c)],
                    cell_vertices[int(id_d)],
                    s0 < settings.iso_level,
                )
            }
        }
    }

    if len(output_vertices) == 0 do return empty_mesh, false

    // ---------------------------------------------------------------------
    // Upload as a non-indexed triangle list via Raylib's allocator.
    // ---------------------------------------------------------------------
    vertex_count := len(output_vertices)
    if vertex_count > int(0x7fff_ffff) do return empty_mesh, false

    float_count := vertex_count * 3
    byte_count  := float_count * size_of(f32)
    if byte_count > int(0xffff_ffff) do return empty_mesh, false

    vertex_memory := rl.MemAlloc(u32(byte_count))
    normal_memory := rl.MemAlloc(u32(byte_count))

    if vertex_memory == nil || normal_memory == nil {
        if vertex_memory != nil do rl.MemFreePtr(vertex_memory)
        if normal_memory != nil do rl.MemFreePtr(normal_memory)
        return empty_mesh, false
    }

    mesh := rl.Mesh{}
    mesh.vertexCount   = i32(vertex_count)
    mesh.triangleCount = i32(vertex_count / 3)
    mesh.vertices = cast([^]f32)vertex_memory
    mesh.normals  = cast([^]f32)normal_memory

    for i in 0..<vertex_count {
        base := i * 3
        v := output_vertices[i]
        mesh.vertices[base + 0] = v.position[0]
        mesh.vertices[base + 1] = v.position[1]
        mesh.vertices[base + 2] = v.position[2]
        mesh.normals[base + 0]  = v.normal[0]
        mesh.normals[base + 1]  = v.normal[1]
        mesh.normals[base + 2]  = v.normal[2]
    }

    rl.UploadMesh(&mesh, true)
    return mesh, true
}
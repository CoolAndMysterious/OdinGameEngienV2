// Dual_Contour.odin
// CPU-side, procedural-SDF -> Raylib Mesh using uniform-grid Dual Contouring.
// Place this file beside the other files in the `renderer` package.
//
// SDF contract:
//   sdf(point, user_data) < iso_level : inside
//   sdf(point, user_data) > iso_level : outside
//   sdf(point, user_data) == iso_level: surface
//
// The SDF remains procedural. The scalar samples created by this file are
// temporary extraction data and are discarded when the function returns.

package renderer

import "core:math"
import rl "vendor:raylib"

DC_SDF_Proc :: #type proc(point: [3]f32, user_data: rawptr) -> f32

DC_Settings :: struct {
    bounds_min:             [3]f32,
    bounds_max:             [3]f32,
    resolution:             [3]u32, // Number of cells, not number of sample points.
    iso_level:              f32,
    edge_refinement_steps:  u32,
    normal_epsilon:         f32, // 0 = derive from cell size.
    qef_regularization:    f32,
    max_cell_count:         u32,
    max_mesh_vertices:      u32,
}

DC_Vertex :: struct {
    position: [3]f32,
    normal:   [3]f32,
}

DC_CUBE_CORNERS :: [8][3]int{
    {0, 0, 0},
    {1, 0, 0},
    {1, 1, 0},
    {0, 1, 0},
    {0, 0, 1},
    {1, 0, 1},
    {1, 1, 1},
    {0, 1, 1},
}

DC_CUBE_EDGES :: [12][2]int{
    {0, 1}, {1, 2}, {2, 3}, {3, 0},
    {4, 5}, {5, 6}, {6, 7}, {7, 4},
    {0, 4}, {1, 5}, {2, 6}, {3, 7},
}

DC_Default_Settings :: proc(
    bounds_min: [3]f32,
    bounds_max: [3]f32,
    resolution: [3]u32,
) -> DC_Settings {
    return DC_Settings{
        bounds_min = bounds_min,
        bounds_max = bounds_max,
        resolution = resolution,
        iso_level = 0.0,
        edge_refinement_steps = 8,
        normal_epsilon = 0.0,
        qef_regularization = 1.0e-6,
        max_cell_count = 2_097_152,
        max_mesh_vertices = 6_000_000,
    }
}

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
    if length_sq <= 1.0e-30 {
        return {0, 1, 0}
    }

    inverse_length := 1.0 / f32(math.sqrt(f64(length_sq)))
    return DC_Scale3(v, inverse_length)
}

DC_Normalize3_Or :: proc(v, fallback: [3]f32) -> [3]f32 {
    if DC_Length_Squared3(v) <= 1.0e-30 {
        return DC_Normalize3(fallback)
    }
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

// Refine a sign-changing grid edge with bisection. This works for general
// continuous implicit functions; it does not require an exact distance field.
DC_Find_Edge_Root :: proc(
    sdf: DC_SDF_Proc,
    user_data: rawptr,
    p0, p1: [3]f32,
    d0, d1, iso_level: f32,
    steps: u32,
) -> [3]f32 {
    if d0 == iso_level do return p0
    if d1 == iso_level do return p1

    if steps == 0 {
        denominator := d1 - d0
        t: f32 = 0.5
        if denominator != 0 do t = (iso_level - d0) / denominator
        return DC_Lerp3(p0, p1, DC_Clamp_F32(t, 0.0, 1.0))
    }

    lo: f32 = 0.0
    hi: f32 = 1.0
    lo_inside := d0 < iso_level

    for step := u32(0); step < steps; step += 1 {
        mid := (lo + hi) * 0.5
        p := DC_Lerp3(p0, p1, mid)
        value := sdf(p, user_data)

        if (value < iso_level) == lo_inside {
            lo = mid
        } else {
            hi = mid
        }
    }

    return DC_Lerp3(p0, p1, (lo + hi) * 0.5)
}

// Numerical gradient. This lets callers provide only a scalar SDF function;
// they do not need to provide an analytic derivative.
DC_SDF_Gradient :: proc(
    sdf: DC_SDF_Proc,
    user_data: rawptr,
    p: [3]f32,
    epsilon: f32,
) -> [3]f32 {
    e := epsilon
    if e <= 0 do e = 1.0e-4

    xp := sdf({p[0] + e, p[1], p[2]}, user_data)
    xm := sdf({p[0] - e, p[1], p[2]}, user_data)
    yp := sdf({p[0], p[1] + e, p[2]}, user_data)
    ym := sdf({p[0], p[1] - e, p[2]}, user_data)
    zp := sdf({p[0], p[1], p[2] + e}, user_data)
    zm := sdf({p[0], p[1], p[2] - e}, user_data)

    return {xp - xm, yp - ym, zp - zm}
}

// Solve a regularized 3x3 QEF using Gaussian elimination with partial pivoting.
// The regularizer biases under-constrained solutions toward the cell center.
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

    // Forward elimination with row pivoting.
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

        if pivot_abs < 1.0e-18 {
            return fallback
        }

        if pivot_row != col {
            temp := augmented[col]
            augmented[col] = augmented[pivot_row]
            augmented[pivot_row] = temp
        }

        pivot := augmented[col][col]
        for k in col..<4 {
            augmented[col][k] /= pivot
        }

        for row in (col + 1)..<3 {
            factor := augmented[row][col]
            for k in col..<4 {
                augmented[row][k] -= factor * augmented[col][k]
            }
        }
    }

    solution: [3]f64
    for reverse_index in 0..<3 {
        row := 2 - reverse_index
        value := augmented[row][3]

        for col in (row + 1)..<3 {
            value -= augmented[row][col] * solution[col]
        }

        solution[row] = value
    }

    return {f32(solution[0]), f32(solution[1]), f32(solution[2])}
}

DC_Append_Triangle :: proc(
    output: ^[dynamic]DC_Vertex,
    a, b, c: DC_Vertex,
) {
    ab := DC_Sub3(b.position, a.position)
    ac := DC_Sub3(c.position, a.position)
    area_normal := DC_Cross3(ab, ac)

    // Skip zero-area or numerically collapsed triangles.
    if DC_Length_Squared3(area_normal) <= 1.0e-30 {
        return
    }

    append(output, a)
    append(output, b)
    append(output, c)
}

// Emit one oriented dual face (quad), triangulated along its shorter diagonal.
DC_Emit_Quad :: proc(
    output: ^[dynamic]DC_Vertex,
    a, b, c, d: DC_Vertex,
    positive_axis_winding: bool,
) {
    // The input order is positive-axis winding. Reverse it when the low-to-high
    // grid edge runs from outside to inside.
    if !positive_axis_winding {
        temp := b
        b = d
        d = temp
    }

    diagonal_ac := DC_Length_Squared3(DC_Sub3(a.position, c.position))
    diagonal_bd := DC_Length_Squared3(DC_Sub3(b.position, d.position))

    if diagonal_ac <= diagonal_bd {
        DC_Append_Triangle(output, a, b, c)
        DC_Append_Triangle(output, a, c, d)
    } else {
        DC_Append_Triangle(output, a, b, d)
        DC_Append_Triangle(output, b, c, d)
    }
}

// Main entry point.
// Returns a Raylib Mesh whose CPU arrays are allocated with Raylib's allocator.
// Release a successful result with rl.UnloadMesh(mesh), while the Raylib context
// is still alive.
Generate_Dual_Contour_Mesh :: proc(
    sdf: DC_SDF_Proc,
    user_data: rawptr,
    settings: DC_Settings,
) -> (rl.Mesh, bool) {
    empty_mesh: rl.Mesh

    nx := int(settings.resolution[0])
    ny := int(settings.resolution[1])
    nz := int(settings.resolution[2])

    if nx < 1 || ny < 1 || nz < 1 {
        return empty_mesh, false
    }

    for axis in 0..<3 {
        if settings.bounds_min[axis] != settings.bounds_min[axis] ||
           settings.bounds_max[axis] != settings.bounds_max[axis] {
            return empty_mesh, false
        }
        if settings.bounds_max[axis] <= settings.bounds_min[axis] {
            return empty_mesh, false
        }
    }

    max_cells := int(settings.max_cell_count)
    if max_cells <= 0 do max_cells = 2_097_152

    // Check before multiplying so unusually large resolutions cannot overflow.
    if nx > max_cells / ny {
        return empty_mesh, false
    }
    xy_cells := nx * ny
    if xy_cells > max_cells / nz {
        return empty_mesh, false
    }
    cell_count := xy_cells * nz

    sample_count := (nx + 1) * (ny + 1) * (nz + 1)

    cell_size := [3]f32{
        (settings.bounds_max[0] - settings.bounds_min[0]) / f32(nx),
        (settings.bounds_max[1] - settings.bounds_min[1]) / f32(ny),
        (settings.bounds_max[2] - settings.bounds_min[2]) / f32(nz),
    }

    min_cell_size := DC_Min_F32(
        cell_size[0],
        DC_Min_F32(cell_size[1], cell_size[2]),
    )

    normal_epsilon := settings.normal_epsilon
    if normal_epsilon <= 0 do normal_epsilon = min_cell_size * 0.25

    // Sample the procedural SDF at grid lattice points. This grid is temporary.
    samples := make([]f32, sample_count)
    defer delete(samples)

    for z := 0; z <= nz; z += 1 {
        for y := 0; y <= ny; y += 1 {
            for x := 0; x <= nx; x += 1 {
                p := DC_Point_On_Grid(x, y, z, settings.bounds_min, cell_size)
                value := sdf(p, user_data)

                // NaNs make inside/outside classification undefined.
                if value != value {
                    return empty_mesh, false
                }

                samples[DC_Grid_Index(x, y, z, nx, ny)] = value
            }
        }
    }

    // One entry per grid cell. -1 means that the cell does not intersect the surface.
    cell_vertex_ids := make([]i32, cell_count)
    defer delete(cell_vertex_ids)

    for i in 0..<cell_count {
        cell_vertex_ids[i] = -1
    }

    // One QEF vertex per active cell.
    cell_vertices: [dynamic]DC_Vertex
    defer delete(cell_vertices)

    // ---------------------------------------------------------------------
    // Pass 1: construct one QEF vertex for each active cell.
    // ---------------------------------------------------------------------
    for z := 0; z < nz; z += 1 {
        for y := 0; y < ny; y += 1 {
            for x := 0; x < nx; x += 1 {
                corner_positions: [8][3]f32
                corner_values: [8]f32

                for corner in 0..<8 {
                    gx := x + DC_CUBE_CORNERS[corner][0]
                    gy := y + DC_CUBE_CORNERS[corner][1]
                    gz := z + DC_CUBE_CORNERS[corner][2]

                    corner_positions[corner] = DC_Point_On_Grid(
                        gx, gy, gz,
                        settings.bounds_min,
                        cell_size,
                    )

                    corner_values[corner] = samples[
                        DC_Grid_Index(gx, gy, gz, nx, ny)
                    ]
                }

                ata: [3][3]f64
                atb: [3]f64
                normal_sum: [3]f32
                mass_point: [3]f32
                hit_count := 0

                // Gather Hermite samples from the cell's 12 edges.
                for edge in 0..<12 {
                    c0 := DC_CUBE_EDGES[edge][0]
                    c1 := DC_CUBE_EDGES[edge][1]
                    d0 := corner_values[c0]
                    d1 := corner_values[c1]

                    inside0 := d0 < settings.iso_level
                    inside1 := d1 < settings.iso_level
                    if inside0 == inside1 {
                        continue
                    }

                    intersection := DC_Find_Edge_Root(
                        sdf,
                        user_data,
                        corner_positions[c0],
                        corner_positions[c1],
                        d0,
                        d1,
                        settings.iso_level,
                        settings.edge_refinement_steps,
                    )

                    normal := DC_SDF_Gradient(
                        sdf,
                        user_data,
                        intersection,
                        normal_epsilon,
                    )

                    // At a non-differentiable/degenerate CSG seam, use the
                    // sign direction along this crossed edge as a fallback.
                    if DC_Length_Squared3(normal) <= 1.0e-30 {
                        edge_direction := DC_Sub3(
                            corner_positions[c1],
                            corner_positions[c0],
                        )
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

                    // QEF: sum(n*n^T) and sum(n * dot(n,p)).
                    plane_offset := f64(DC_Dot3(normal, intersection))
                    for row in 0..<3 {
                        atb[row] += f64(normal[row]) * plane_offset
                        for col in 0..<3 {
                            ata[row][col] += f64(normal[row]) * f64(normal[col])
                        }
                    }
                }

                if hit_count == 0 {
                    continue
                }

                inverse_hit_count := 1.0 / f32(hit_count)
                mass_point = DC_Scale3(mass_point, inverse_hit_count)

                cell_min := DC_Point_On_Grid(x, y, z, settings.bounds_min, cell_size)
                cell_max := DC_Add3(cell_min, cell_size)
                cell_center := DC_Scale3(DC_Add3(cell_min, cell_max), 0.5)

                qef_position := DC_Solve_QEF(
                    ata,
                    atb,
                    cell_center,
                    mass_point,
                    settings.qef_regularization,
                )

                // Keep the dual vertex inside its own cell. This is a useful
                // stability constraint for uniform-grid dual contouring.
                qef_position[0] = DC_Clamp_F32(qef_position[0], cell_min[0], cell_max[0])
                qef_position[1] = DC_Clamp_F32(qef_position[1], cell_min[1], cell_max[1])
                qef_position[2] = DC_Clamp_F32(qef_position[2], cell_min[2], cell_max[2])

                final_normal := DC_SDF_Gradient(
                    sdf,
                    user_data,
                    qef_position,
                    normal_epsilon,
                )

                if DC_Length_Squared3(final_normal) <= 1.0e-30 {
                    final_normal = normal_sum
                }

                final_normal = DC_Normalize3_Or(
                    final_normal,
                    DC_Normalize3(normal_sum),
                )

                vertex_id := len(cell_vertices)
                append(&cell_vertices, DC_Vertex{
                    position = qef_position,
                    normal = final_normal,
                })

                cell_vertex_ids[DC_Cell_Index(x, y, z, nx, ny)] = i32(vertex_id)
            }
        }
    }

    if len(cell_vertices) == 0 {
        return empty_mesh, false
    }

    // ---------------------------------------------------------------------
    // Pass 2: create one quad around every sign-changing grid edge.
    // Each quad connects the four active cells surrounding that edge.
    // ---------------------------------------------------------------------
    output_vertices: [dynamic]DC_Vertex
    defer delete(output_vertices)

    max_output := int(settings.max_mesh_vertices)
    if max_output <= 0 do max_output = 6_000_000

    // X-oriented primal edges. A->B->C->D has +X winding.
    for z := 1; z < nz; z += 1 {
        for y := 1; y < ny; y += 1 {
            for x := 0; x < nx; x += 1 {
                sample0 := samples[DC_Grid_Index(x, y, z, nx, ny)]
                sample1 := samples[DC_Grid_Index(x + 1, y, z, nx, ny)]
                inside0 := sample0 < settings.iso_level
                inside1 := sample1 < settings.iso_level
                if inside0 == inside1 do continue

                id_a := cell_vertex_ids[DC_Cell_Index(x, y - 1, z - 1, nx, ny)]
                id_b := cell_vertex_ids[DC_Cell_Index(x, y, z - 1, nx, ny)]
                id_c := cell_vertex_ids[DC_Cell_Index(x, y, z, nx, ny)]
                id_d := cell_vertex_ids[DC_Cell_Index(x, y - 1, z, nx, ny)]

                if id_a < 0 || id_b < 0 || id_c < 0 || id_d < 0 do continue
                if len(output_vertices) + 6 > max_output do return empty_mesh, false

                DC_Emit_Quad(
                    &output_vertices,
                    cell_vertices[int(id_a)],
                    cell_vertices[int(id_b)],
                    cell_vertices[int(id_c)],
                    cell_vertices[int(id_d)],
                    inside0,
                )
            }
        }
    }

    // Y-oriented primal edges. A->B->C->D has +Y winding.
    for z := 1; z < nz; z += 1 {
        for y := 0; y < ny; y += 1 {
            for x := 1; x < nx; x += 1 {
                sample0 := samples[DC_Grid_Index(x, y, z, nx, ny)]
                sample1 := samples[DC_Grid_Index(x, y + 1, z, nx, ny)]
                inside0 := sample0 < settings.iso_level
                inside1 := sample1 < settings.iso_level
                if inside0 == inside1 do continue

                id_a := cell_vertex_ids[DC_Cell_Index(x - 1, y, z - 1, nx, ny)]
                id_b := cell_vertex_ids[DC_Cell_Index(x - 1, y, z, nx, ny)]
                id_c := cell_vertex_ids[DC_Cell_Index(x, y, z, nx, ny)]
                id_d := cell_vertex_ids[DC_Cell_Index(x, y, z - 1, nx, ny)]

                if id_a < 0 || id_b < 0 || id_c < 0 || id_d < 0 do continue
                if len(output_vertices) + 6 > max_output do return empty_mesh, false

                DC_Emit_Quad(
                    &output_vertices,
                    cell_vertices[int(id_a)],
                    cell_vertices[int(id_b)],
                    cell_vertices[int(id_c)],
                    cell_vertices[int(id_d)],
                    inside0,
                )
            }
        }
    }

    // Z-oriented primal edges. A->B->C->D has +Z winding.
    for z := 0; z < nz; z += 1 {
        for y := 1; y < ny; y += 1 {
            for x := 1; x < nx; x += 1 {
                sample0 := samples[DC_Grid_Index(x, y, z, nx, ny)]
                sample1 := samples[DC_Grid_Index(x, y, z + 1, nx, ny)]
                inside0 := sample0 < settings.iso_level
                inside1 := sample1 < settings.iso_level
                if inside0 == inside1 do continue

                id_a := cell_vertex_ids[DC_Cell_Index(x - 1, y - 1, z, nx, ny)]
                id_b := cell_vertex_ids[DC_Cell_Index(x, y - 1, z, nx, ny)]
                id_c := cell_vertex_ids[DC_Cell_Index(x, y, z, nx, ny)]
                id_d := cell_vertex_ids[DC_Cell_Index(x - 1, y, z, nx, ny)]

                if id_a < 0 || id_b < 0 || id_c < 0 || id_d < 0 do continue
                if len(output_vertices) + 6 > max_output do return empty_mesh, false

                DC_Emit_Quad(
                    &output_vertices,
                    cell_vertices[int(id_a)],
                    cell_vertices[int(id_b)],
                    cell_vertices[int(id_c)],
                    cell_vertices[int(id_d)],
                    inside0,
                )
            }
        }
    }

    if len(output_vertices) == 0 {
        return empty_mesh, false
    }

    // This implementation emits a non-indexed triangle list. Raylib's Mesh
    // therefore only needs vertices and normals; each triangle owns 3 vertices.
    vertex_count := len(output_vertices)
    if vertex_count > int(0x7fff_ffff) {
        return empty_mesh, false
    }

    float_count := vertex_count * 3
    byte_count := float_count * size_of(f32)
    if byte_count > int(0xffff_ffff) {
        return empty_mesh, false
    }

    vertex_memory := rl.MemAlloc(u32(byte_count))
    normal_memory := rl.MemAlloc(u32(byte_count))

    if vertex_memory == nil || normal_memory == nil {
        if vertex_memory != nil do rl.MemFreePtr(vertex_memory)
        if normal_memory != nil do rl.MemFreePtr(normal_memory)
        return empty_mesh, false
    }

    mesh := rl.Mesh{}
    mesh.vertexCount = i32(vertex_count)
    mesh.triangleCount = i32(vertex_count / 3)
    mesh.vertices = cast([^]f32)vertex_memory
    mesh.normals = cast([^]f32)normal_memory

    for i in 0..<vertex_count {
        base := i * 3
        v := output_vertices[i]

        mesh.vertices[base + 0] = v.position[0]
        mesh.vertices[base + 1] = v.position[1]
        mesh.vertices[base + 2] = v.position[2]

        mesh.normals[base + 0] = v.normal[0]
        mesh.normals[base + 1] = v.normal[1]
        mesh.normals[base + 2] = v.normal[2]
    }

    // true marks this mesh as dynamic, appropriate for regenerated cluster meshes.
    rl.UploadMesh(&mesh, true)

    return mesh, true
}

// -----------------------------------------------------------------------------
// Example SDF callbacks. These are examples only; the mesher accepts any proc
// with the DC_SDF_Proc signature, including a long SDF/CSG evaluation function.
// -----------------------------------------------------------------------------

DC_Sphere_Data :: struct {
    center: [3]f32,
    radius: f32,
}

DC_Sphere_SDF :: proc(point: [3]f32, user_data: rawptr) -> f32 {
    data := cast(^DC_Sphere_Data)user_data
    delta := DC_Sub3(point, data.center)
    return f32(math.sqrt(f64(DC_Length_Squared3(delta)))) - data.radius
}

// Example: keep only the x >= cut_x half of a sphere, then subtract a cylinder
// running along the X axis to create a tunnel through the remaining half.
DC_Half_Sphere_With_Tunnel_Data :: struct {
    center: [3]f32,
    radius: f32,
    cut_x: f32,
    tunnel_radius: f32,
}

DC_Half_Sphere_With_Tunnel_SDF :: proc(point: [3]f32, user_data: rawptr) -> f32 {
    data := cast(^DC_Half_Sphere_With_Tunnel_Data)user_data

    sphere_delta := DC_Sub3(point, data.center)
    sphere_distance := f32(math.sqrt(f64(DC_Length_Squared3(sphere_delta)))) - data.radius

    // Half-space x >= cut_x. Its negative side is the kept side.
    half_space_distance := data.cut_x - point[0]
    half_sphere_distance := DC_Max_F32(sphere_distance, half_space_distance)

    // Infinite cylinder along X; remove its interior from the half-sphere.
    dy := point[1] - data.center[1]
    dz := point[2] - data.center[2]
    cylinder_distance := f32(math.sqrt(f64(dy*dy + dz*dz))) - data.tunnel_radius

    // Difference A\B = max(A, -B).
    return DC_Max_F32(half_sphere_distance, -cylinder_distance)
}

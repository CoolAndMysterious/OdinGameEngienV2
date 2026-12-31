package Tree64

import "core:math"
import "core:math/bits"

// Bulk operations leave both inputs owned by the caller. Each nonempty
// result owns its own records. Destroy the inputs only after success.
//
// Merge performs a set union in A's local grid. Offset B by whole cells.
// Use reject_overlap = true when fusion must preserve both particle counts.
Merge :: proc(
    storage: ^Storage, a, b: ^Geometry, offset: Cell = {},
    reject_overlap: bool = false,
) -> (Geometry, bool) {
    sources := [2]^Geometry{a, b}
    shifts := [2]Cell{Cell{}, offset}
    low, high: Cell
    found := false

    // Preflight the actual occupied bounds. Root cubes may be mostly empty.
    for src, i in sources {
        it: Cell_Iterator
        for p in Visit_Cells(storage, src, &it) {
            for axis in 0..<3 {
                q := i64(p[axis]) + i64(shifts[i][axis])
                if q < -2147483648 || q > 2147483647 do return {}, false
                if !found || q < i64(low[axis]) do low[axis] = i32(q)
                if !found || q > i64(high[axis]) do high[axis] = i32(q)
                if i64(high[axis]) - i64(low[axis]) >= MAX_TREE_SIDE do return {}, false
            }
            found = true
        }
    }

    result: Geometry
    for src, i in sources {
        it: Cell_Iterator
        for p in Visit_Cells(storage, src, &it) {
            changed, ok := Set_Cell(storage, &result, p + shifts[i], true, &low)
            if !ok || (reject_overlap && !changed) {
                Destroy_Geometry(storage, &result)
                return {}, false
            }
        }
    }
    return result, true
}

// Plane equation dot(normal, cell) = offset. Integer coordinates denote
// particle centres. The plane itself belongs to the second result.
Slice :: proc(
    storage: ^Storage, source: ^Geometry, normal: [3]f64, offset: f64,
) -> (negative, positive: Geometry, ok: bool) {
    if (normal == [3]f64{}) || math.is_nan(offset) || math.is_inf(offset) {
        return {}, {}, false
    }
    for x in normal {
        if math.is_nan(x) || math.is_inf(x) do return {}, {}, false
    }

    halves: [2]Geometry
    it: Cell_Iterator
    for p in Visit_Cells(storage, source, &it) {
        dot := normal.x * f64(p.x) + normal.y * f64(p.y) + normal.z * f64(p.z)
        inserted := false
        if !math.is_inf(dot) && !math.is_nan(dot) {
            side := 0 if dot < offset else 1
            _, inserted = Set_Cell(storage, &halves[side], p, true, &source.origin)
        }
        if !inserted {
            Destroy_Geometry(storage, &halves[0])
            Destroy_Geometry(storage, &halves[1])
            return {}, {}, false
        }
    }
    Shrink_Root(storage, &halves[0])
    Shrink_Root(storage, &halves[1])
    return halves[0], halves[1], true
}

// Extract face-connected components. One bit per cell in the root cube
// records unvisited occupancy. Frontier entries are local linear indices.
// On success destroy each result and delete the returned array when done.
Split :: proc(storage: ^Storage, source: ^Geometry) -> ([dynamic]Geometry, bool) {
    parts: [dynamic]Geometry
    if source.particle_count == 0 do return parts, true
    side := int(SIZE) << (2 * source.root_level)
    area := side * side
    volume := area * side

    // A completely filled cube is connected. Clone the single root
    // record and avoid expanding as many as 1024 cubed cells.
    if int(source.particle_count) == volume {
        if resize(&parts, 1) != nil do return nil, false
        copy_root := source^
        if source.root_level == 0 {
            index, _, ok := Allocate_Block(storage, Leaf, 1)
            if !ok {
                delete(parts)
                return nil, false
            }
            storage.leaves[index] = FULL
            copy_root.root_index = index
        } else {
            index, _, ok := Allocate_Block(storage, Node, 1)
            if !ok {
                delete(parts)
                return nil, false
            }
            storage.nodes[index] = {solid = FULL}
            copy_root.root_index = index
        }
        parts[0] = copy_root
        return parts, true
    }

    remaining: [dynamic]u64
    frontier: [dynamic]u32
    defer delete(remaining)
    defer delete(frontier)
    if resize(&remaining, volume / 64) != nil do return nil, false

    it: Cell_Iterator
    for p in Visit_Cells(storage, source, &it) {
        d := p - source.origin
        k := int(d.x) + int(d.y) * side + int(d.z) * area
        remaining[k >> 6] |= u64(1) << u32(k & 63)
    }

    // Every discovered cell is cleared before it joins the frontier.
    committed := false
    defer {
        if !committed {
            for &part in parts do Destroy_Geometry(storage, &part)
            delete(parts)
        }
    }

    strides := [3]int{1, side, area}
    for word in 0..<len(remaining) {
        for remaining[word] != 0 {
            seed := word * 64 + int(bits.trailing_zeros(remaining[word]))
            remaining[word] &= remaining[word] - 1
            if _, err := append(&frontier, u32(seed)); err != nil do return nil, false
            if _, err := append(&parts, Geometry{}); err != nil do return nil, false
            part := &parts[len(parts) - 1]

            for len(frontier) > 0 {
                k := int(pop(&frontier))
                xyz := [3]int{k % side, (k / side) % side, k / area}
                p := source.origin + Cell{i32(xyz.x), i32(xyz.y), i32(xyz.z)}
                _, inserted := Set_Cell(storage, part, p, true, &source.origin)
                if !inserted do return nil, false

                for stride, axis in strides {
                    for step in ([2]int{-1, 1}) {
                        coord := xyz[axis] + step
                        if coord < 0 || coord >= side do continue
                        other := k + step * stride
                        mask := u64(1) << u32(other & 63)
                        if (remaining[other >> 6] & mask) == 0 do continue
                        remaining[other >> 6] &~= mask
                        if _, err := append(&frontier, u32(other)); err != nil do return nil, false
                    }
                }
            }
            Shrink_Root(storage, part)
        }
    }
    committed = true
    return parts, true
}

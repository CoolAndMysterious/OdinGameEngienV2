package Tree64

import "core:math/bits"

Child_State :: enum { Empty, Solid, Mixed }

// Work in object-local coordinates. Widen before subtracting to handle
// probes near opposite ends of the signed i32 coordinate range.
In_Bounds :: proc(g: ^Geometry, cell: Cell) -> bool {
    if g.particle_count == 0 || g.root_level >= MAX_TREE_LEVELS do return false
    side := i64(SIZE) << (2 * g.root_level)
    for axis in 0..<3 {
        d := i64(cell[axis]) - i64(g.origin[axis])
        if d < 0 || d >= side do return false
    }
    return true
}

// The rank is the number of mixed children before this spatial slot.
// For Mixed, first + rank is the pool index. For Empty or Solid the same
// rank tells an editor where a new mixed child would have to be inserted.
Get_Child :: proc(node: Node, slot: u32) -> (state: Child_State, rank: u32) {
    assert(slot < CAPACITY && (node.solid & node.mixed) == 0)
    bit := u64(1) << slot
    rank = Count_Bits(node.mixed & (bit - 1))
    if (node.solid & bit) != 0 do return .Solid, rank
    if (node.mixed & bit) != 0 do return .Mixed, rank
    return .Empty, rank
}

Has_Cell :: proc(storage: ^Storage, g: ^Geometry, cell: Cell) -> bool {
    if !In_Bounds(g, cell) do return false
    local := cell - g.origin
    index := g.root_index
    for level := g.root_level; level > 0; level -= 1 {
        node := storage.nodes[index]
        state, rank := Get_Child(node, Get_Index(local, level))
        switch state {
        case .Empty: return false
        case .Solid: return true
        case .Mixed: index = node.first + rank
        }
    }
    return Has_Bit(storage.leaves[index], Get_Index(local))
}

// An iterator holds at most one frame per level. For a solid child we
// synthesize a full mask. No real child allocation is needed.
Cell_Iterator :: struct {
    started: bool,
    level: u32,
    frames: [MAX_TREE_LEVELS]struct {
        origin: Cell,
        remaining: u64,
        solid: u64,
        next_child: int,
    },
}

// Use a fresh zeroed iterator per traversal. Do not edit or destroy the
// source during iteration. Creating another tree in the same pool is safe.
Visit_Cells :: proc(
    storage: ^Storage, g: ^Geometry, it: ^Cell_Iterator,
) -> (Cell, bool) {
    if g.particle_count == 0 do return {}, false

    if !it.started {
        it.started = true
        it.level = g.root_level
        root := &it.frames[it.level]
        root.origin = g.origin
        if it.level == 0 {
            root.remaining = storage.leaves[g.root_index]
        } else {
            node := storage.nodes[g.root_index]
            root.remaining = node.solid | node.mixed
            root.solid = node.solid
            root.next_child = int(node.first)
        }
    }

    for {
        frame := &it.frames[it.level]
        if frame.remaining == 0 {
            if it.level == g.root_level do return {}, false
            it.level += 1
            continue
        }

        slot := u32(bits.trailing_zeros(frame.remaining))
        frame.remaining &= frame.remaining - 1
        p := frame.origin + Get_Cell(slot, it.level)
        if it.level == 0 do return p, true

        it.level -= 1
        child := &it.frames[it.level]
        child^ = {origin = p}
        if Has_Bit(frame.solid, slot) {
            child.remaining = FULL
            child.solid = FULL
        } else {
            index := frame.next_child
            frame.next_child += 1
            if it.level == 0 {
                child.remaining = storage.leaves[index]
            } else {
                node := storage.nodes[index]
                child.remaining = node.solid | node.mixed
                child.solid = node.solid
                child.next_child = int(node.first)
            }
        }
    }
}

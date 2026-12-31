package Tree64

import "core:math/bits"

// A node owns one consecutive block of records for its mixed children.
// Walk the descendants before returning that block. The caller owns the
// record holding 'node' itself, which might be one of several siblings.
Release_Subtree :: proc(storage: ^Storage, node: Node, level: u32) {
    assert(level > 0)
    count := Count_Bits(node.mixed)
    if count == 0 do return

    if level == 1 {
        if !Free_Block(storage, Leaf, node.first, node.capacity) {
            panic("Tree64 could not release a leaf block")
        }
    } else {
        for i in 0..<count {
            Release_Subtree(storage, storage.nodes[node.first + i], level - 1)
        }
        if !Free_Block(storage, Node, node.first, node.capacity) {
            panic("Tree64 could not release a node block")
        }
    }
}

// Each nonempty geometry owns one standalone root record.
Destroy_Geometry :: proc(storage: ^Storage, g: ^Geometry) {
    if g.particle_count > 0 {
        if g.root_level == 0 {
            if !Free_Block(storage, Leaf, g.root_index, 1) do panic("Tree64 leaf root release failed")
        } else {
            Release_Subtree(storage, storage.nodes[g.root_index], g.root_level)
            if !Free_Block(storage, Node, g.root_index, 1) do panic("Tree64 node root release failed")
        }
    }
    g^ = {}
}

// Wrap the previous root in one larger node. The lower corner can move
// by whole old-root widths. Existing cell coordinates never change.
Grow_Root :: proc(storage: ^Storage, g: ^Geometry, cell: Cell) -> (grown, ok: bool) {
    if g.particle_count == 0 || g.root_level + 1 >= MAX_TREE_LEVELS do return false, true

    side := i64(SIZE) << (2 * g.root_level)
    origin := g.origin
    old_slot: Cell
    for axis in 0..<3 {
        gap := i64(origin[axis]) - i64(cell[axis])
        if gap <= 0 do continue
        steps := min(i64(SIZE - 1), (gap + side - 1) / side)
        low := i64(origin[axis]) - steps * side
        if low < -2147483648 do return false, true
        origin[axis] = i32(low)
        old_slot[axis] = i32(steps)
    }

    index, _, allocated := Allocate_Block(storage, Node, 1)
    if !allocated do return false, false
    bit := u64(1) << Get_Index(old_slot)
    full := false
    if g.root_level == 0 {
        full = storage.leaves[g.root_index] == FULL
    } else {
        full = storage.nodes[g.root_index].solid == FULL
    }

    if full {
        // A solid bit now represents the entire previous root.
        storage.nodes[index] = {solid = bit}
        if g.root_level == 0 {
            if !Free_Block(storage, Leaf, g.root_index, 1) do panic("Tree64 full leaf release failed")
        } else {
            if !Free_Block(storage, Node, g.root_index, 1) do panic("Tree64 full node release failed")
        }
    } else {
        storage.nodes[index] = {mixed = bit, first = g.root_index, capacity = 1}
    }

    g.origin = origin
    g.root_index = index
    g.root_level += 1
    return true, true
}

// Trim as many single-child levels as possible. A failed optional shrink
// leaves a larger, valid tree. A root must own a block of exactly one.
Shrink_Root :: proc(storage: ^Storage, g: ^Geometry) {
    for g.particle_count > 0 && g.root_level > 0 {
        parent := storage.nodes[g.root_index]
        mask := parent.solid | parent.mixed
        if Count_Bits(mask) != 1 do return

        slot := u32(bits.trailing_zeros(mask))
        index := parent.first
        if parent.solid != 0 {
            if g.root_level == 1 {
                leaf, _, ok := Allocate_Block(storage, Leaf, 1)
                if !ok do return
                storage.leaves[leaf] = FULL
                index = leaf
            } else {
                // Reuse the existing root record for the smaller solid node.
                index = g.root_index
                storage.nodes[index] = {solid = FULL}
            }
        } else if parent.capacity != 1 {
            // A previous optional block shrink ran out of memory. The
            // larger allocation cannot be promoted as a one-record root.
            return
        }

        if g.root_level == 1 || index != g.root_index {
            if !Free_Block(storage, Node, g.root_index, 1) do panic("Tree64 parent release failed")
        }
        g.origin += Get_Cell(slot, g.root_level)
        g.root_index = index
        g.root_level -= 1
    }
}

// Keep mixed siblings in ascending spatial order. The parent is a
// local copy, so a relocation of storage.nodes cannot invalidate it.
Update_Child :: proc(
    storage: ^Storage, parent: ^Node, slot, rank: u32, child: $T,
) -> bool where T == Leaf || T == Node {
    full, empty: bool
    when T == Leaf {
        full = child == FULL
        empty = child == 0
    } else {
        full = child.solid == FULL
        empty = (child.solid | child.mixed) == 0
    }

    was_mixed := Has_Bit(parent.mixed, slot)
    mixed := !full && !empty
    count := Count_Bits(parent.mixed)
    pool, _ := Get_Pool(storage, T)

    if mixed && !was_mixed {
        start, capacity, ok := Resize_Block(
            storage, T, parent.first, parent.capacity, count, count + 1,
        )
        if !ok do return false
        parent.first, parent.capacity = start, capacity
        at := int(start) + int(rank)
        end := int(start) + int(count)
        // Overlapping copy shifts the tail one slot to the right.
        copy(pool^[at + 1:end + 1], pool^[at:end])
    } else if was_mixed && !mixed {
        at := int(parent.first) + int(rank)
        end := int(parent.first) + int(count)
        copy(pool^[at:end - 1], pool^[at + 1:end])
        zero: T
        pool^[end - 1] = zero
        start, capacity, ok := Resize_Block(
            storage, T, parent.first, parent.capacity, count - 1, count - 1,
        )
        if ok {
            parent.first, parent.capacity = start, capacity
        } else if count == 1 {
            panic("Tree64 could not return an empty child block")
        }
        // For surviving children the old, larger block is still usable.
    }

    if mixed do pool^[parent.first + rank] = child
    Set_Bit(&parent.solid, slot, full)
    Set_Bit(&parent.mixed, slot, mixed)
    return true
}

// The caller has checked bounds and determined that the bit will change.
// Only the selected path is expanded. Uniform children fold into masks
// again as the recursion returns.
Edit_Cell :: proc(
    storage: ^Storage, parent: ^Node, level: u32, local: Cell, occupied: bool,
) -> bool {
    assert(level > 0)
    slot := Get_Index(local, level)
    state, rank := Get_Child(parent^, slot)
    if level == 1 {
        leaf: Leaf
        switch state {
        case .Empty: leaf = 0
        case .Solid: leaf = FULL
        case .Mixed: leaf = storage.leaves[parent.first + rank]
        }
        Set_Bit(&leaf, Get_Index(local), occupied)
        return Update_Child(storage, parent, slot, rank, leaf)
    }

    child: Node
    switch state {
    case .Empty: child = {}
    case .Solid: child.solid = FULL
    case .Mixed: child = storage.nodes[parent.first + rank]
    }
    if !Edit_Cell(storage, &child, level - 1, local, occupied) do return false
    if !Update_Child(storage, parent, slot, rank, child) {
        // Only inserting a previously absent branch needs a larger block.
        assert(state != .Mixed)
        Release_Subtree(storage, child, level - 1)
        return false
    }
    return true
}

// Main entry point. An unchanged bit is a successful no-op.
// The optional anchor gives bulk builders a lower corner for the first
// cell. Individual edits can omit it. It never moves an existing object.
Set_Cell :: proc(
    storage: ^Storage, g: ^Geometry, cell: Cell, occupied: bool,
    anchor: ^Cell = nil,
) -> (changed, ok: bool) {
    if Has_Cell(storage, g, cell) == occupied do return false, true
    if !occupied && g.particle_count == 1 {
        Destroy_Geometry(storage, g)
        return true, true
    }

    fresh := g.particle_count == 0
    if fresh {
        origin := cell
        if anchor != nil do origin = anchor^
        level: u32
        for axis in 0..<3 {
            d := i64(cell[axis]) - i64(origin[axis])
            if d < 0 || d >= MAX_TREE_SIDE do return false, false
            for d >= (i64(SIZE) << (2 * level)) do level += 1
        }
        first: u32
        if level == 0 {
            index, _, allocated := Allocate_Block(storage, Leaf, 1)
            if !allocated do return false, false
            first = index
        } else {
            index, _, allocated := Allocate_Block(storage, Node, 1)
            if !allocated do return false, false
            first = index
        }
        g^ = {origin = origin, root_level = level, root_index = first}
    } else {
        for !In_Bounds(g, cell) {
            grew, enough_memory := Grow_Root(storage, g, cell)
            if grew do continue

            // An old, off-centre root can hit the depth limit even when
            // all occupied cells would fit with a tighter origin.
            Shrink_Root(storage, g)
            if !enough_memory || anchor != nil || g.particle_count == MAX_CAPACITY {
                return false, false
            }
            extra: Geometry
            _, made := Set_Cell(storage, &extra, cell, true)
            if !made do return false, false
            defer Destroy_Geometry(storage, &extra)
            combined, merged := Merge(storage, g, &extra)
            if !merged do return false, false
            Destroy_Geometry(storage, g)
            g^ = combined
            return true, true
        }
    }

    local := cell - g.origin
    if g.root_level == 0 {
        Set_Bit(&storage.leaves[g.root_index], Get_Index(local), occupied)
    } else {
        root := storage.nodes[g.root_index]
        if !Edit_Cell(storage, &root, g.root_level, local, occupied) {
            if fresh {
                if !Free_Block(storage, Node, g.root_index, 1) do panic("Tree64 rollback failed")
                g^ = {}
            } else {
                Shrink_Root(storage, g)
            }
            return false, false
        }
        storage.nodes[g.root_index] = root
    }

    if occupied {
        g.particle_count += 1
    } else {
        g.particle_count -= 1
        Shrink_Root(storage, g)
    }
    return true, true
}

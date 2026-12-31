package Tree64

import "core:mem"

INITIAL_POOL_CAPACITY :: 1024
MAX_POOL_LENGTH       :: 1 << 32

#assert(size_of(int) == 8)
#assert(CAPACITY == 1 << (BLOCK_CLASSES - 1))

// Block classes represent 1, 2, 4, 8, 16, 32 or 64 records.
Get_Block_Class :: proc(count: u32) -> (int, u32) {
    if count == 0 || count > CAPACITY do return -1, 0
    class := 0
    size := u32(1)
    for size < count {
        size <<= 1
        class += 1
    }
    return class, size
}

Get_Pool :: proc(storage: ^Storage, $T: typeid) -> (^[dynamic]T, ^Free_Lists)
    where T == Leaf || T == Node {
    when T == Leaf {
        return &storage.leaves, &storage.free_leaves
    } else {
        return &storage.nodes, &storage.free_nodes
    }
}

// One writer owns the pools. Keep indices across allocations. A reserve
// can relocate an entire array and invalidate pointers to its records.
Allocate_Block :: proc(
    storage: ^Storage, $T: typeid, count: u32,
) -> (first, capacity: u32, ok: bool) {
    class, size := Get_Block_Class(count)
    if class < 0 do return 0, 0, false

    pool, lists := Get_Pool(storage, T)
    list := &lists.blocks[class]
    if len(list^) > 0 {
        start := pop(list)
        a := int(start)
        mem.zero_slice(pool^[a:a + int(size)])
        return start, size, true
    }

    start := len(pool^)
    end := start + int(size)
    if end > MAX_POOL_LENGTH do return 0, 0, false

    // Reserve extra space, then expose just this block.
    if end > cap(pool^) {
        target := max(INITIAL_POOL_CAPACITY, cap(pool^) * 2)
        target = min(max(target, end), MAX_POOL_LENGTH)
        if reserve(pool, target) != nil do return 0, 0, false
    }
    if resize(pool, end) != nil do return 0, 0, false
    return u32(start), size, true
}

// Only the owner may release a block, once, with the exact capacity.
// No descendants are released here. That is a geometry operation.
Free_Block :: proc(
    storage: ^Storage, $T: typeid, first, capacity: u32,
) -> bool {
    class, size := Get_Block_Class(capacity)
    if class < 0 || size != capacity do return false
    pool, lists := Get_Pool(storage, T)
    if int(first) + int(capacity) > len(pool^) do return false

    _, err := append(&lists.blocks[class], first)
    return err == nil
}

// Keep the first 'keep' records in order. A zero capacity creates a
// block, a zero requirement releases it. Failure leaves ownership intact.
Resize_Block :: proc(
    storage: ^Storage, $T: typeid,
    first, capacity, keep, required: u32,
) -> (u32, u32, bool) {
    if keep > capacity || keep > required || required > CAPACITY {
        return first, capacity, false
    }
    if capacity == 0 {
        if required == 0 do return 0, 0, true
        return Allocate_Block(storage, T, required)
    }
    if required == 0 {
        if !Free_Block(storage, T, first, capacity) do return first, capacity, false
        return 0, 0, true
    }

    pool, lists := Get_Pool(storage, T)
    old_class, old_size := Get_Block_Class(capacity)
    if old_class < 0 || old_size != capacity || int(first) + int(capacity) > len(pool^) {
        return first, capacity, false
    }

    _, new_size := Get_Block_Class(required)
    if new_size == capacity {
        a := int(first)
        if required > keep {
            mem.zero_slice(pool^[a + int(keep):a + int(required)])
        }
        return first, capacity, true
    }

    // A different class uses a different list. Reserve the return slot
    // before acquiring a replacement so the commit cannot need more memory.
    old_list := &lists.blocks[old_class]
    if len(old_list^) == cap(old_list^) {
        if reserve(old_list, max(8, cap(old_list^) * 2)) != nil {
            return first, capacity, false
        }
    }

    dst, size, ok := Allocate_Block(storage, T, required)
    if !ok do return first, capacity, false

    a, b, n := int(first), int(dst), int(keep)
    copy(pool^[b:b + n], pool^[a:a + n])
    _, err := append(old_list, first)
    if err != nil do panic("Tree64 lost its reserved free-list slot")
    return dst, size, true
}

// Shutdown only. All Geometry values referencing this storage expire.
Destroy_Storage :: proc(storage: ^Storage) {
    delete(storage.leaves)
    delete(storage.nodes)
    for i in 0..<BLOCK_CLASSES {
        delete(storage.free_leaves.blocks[i])
        delete(storage.free_nodes.blocks[i])
    }
    storage^ = {}
}

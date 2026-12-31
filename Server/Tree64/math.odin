package Tree64

import "core:math/bits"

#assert(SIZE == 4 && CAPACITY == 64)

// Pass a coordinate relative to the root. Every level consumes two
// bits per axis. At level zero the index selects an individual particle.
Get_Index :: proc(cell: Cell, level: u32 = 0) -> u32 {
    assert(level < MAX_TREE_LEVELS)
    shift := level * 2
    x := (cell.x >> shift) & 3
    y := (cell.y >> shift) & 3
    z := (cell.z >> shift) & 3
    return u32(x + y * SIZE + z * SIZE * SIZE)
}

// Add these offsets along a path, starting at geometry.origin.
Get_Cell :: proc(index: u32, level: u32 = 0) -> Cell {
    assert(index < CAPACITY && level < MAX_TREE_LEVELS)
    shift := level * 2
    return Cell{
        i32(index & 3) << shift,
        i32((index >> 2) & 3) << shift,
        i32((index >> 4) & 3) << shift,
    }
}

Set_Bit :: proc(mask: ^u64, index: u32, occupied: bool) -> bool {
    assert(index < CAPACITY)
    before := mask^
    bit := u64(1) << index
    if occupied {
        mask^ |= bit
    } else {
        mask^ &~= bit
    }
    return mask^ != before
}

Has_Bit :: proc(mask: u64, index: u32) -> bool {
    assert(index < CAPACITY)
    return (mask & (u64(1) << index)) != 0
}

Count_Bits :: proc(mask: u64) -> u32 {
    return u32(bits.count_ones(mask))
}

package Tree64

// Configuration.

MAX_TREE_LEVELS :: 5

SIZE     :: 4
CAPACITY :: 64

MAX_TREE_SIDE :: 1 << (2 * MAX_TREE_LEVELS)
MAX_CAPACITY  :: MAX_TREE_SIDE * MAX_TREE_SIDE * MAX_TREE_SIDE

BLOCK_CLASSES :: 7
FULL :: ~u64(0)

// Geometry.

Cell :: [3]i32
Leaf :: u64

Node :: struct {
    solid: u64,
    mixed: u64,

    first: u32,
    capacity: u32,
}
// Memory management.
Free_Lists :: struct {
    blocks: [BLOCK_CLASSES][dynamic]u32,
}
Storage :: struct {
    leaves: [dynamic]Leaf,
    nodes: [dynamic]Node,

    free_leaves: Free_Lists,
    free_nodes: Free_Lists,
}


Geometry :: struct {
    origin: Cell,
    
    root_index: u32,
    root_level: u32,
    particle_count: u32,
}

// Memory layout verification.

#assert(size_of(Cell)     == 12)
#assert(size_of(Leaf)     == 8)
#assert(size_of(Node)     == 24)
#assert(size_of(Geometry) == 24)

#assert(MAX_TREE_LEVELS <= 5)
#assert(MAX_TREE_LEVELS >= 1)

#assert(SIZE * SIZE * SIZE == CAPACITY)
#assert(CAPACITY == size_of(Leaf) * 8)
#assert(1 << (BLOCK_CLASSES - 1) == CAPACITY)
package ECS

import "core:sync"


ECS :: struct {
    entity_state: [dynamic]Entity_State,
    free_entities: [dynamic]Entity,
    next_entity: Entity,
    entity_capacity: int,
    tags: [dynamic]Tag_Bits,

    positions: #soa[dynamic]Position,
    rotations: #soa[dynamic]Rotation,
    velocities: #soa[dynamic]Velocity,

    mesh: map[Entity]Density_Grid,
}

Scene :: struct {
    mutex: sync.Mutex,
    Entities:  [dynamic]Entity,
    Positions: [dynamic]Position,
    Rotations: [dynamic]Rotation,
    Velocities: [dynamic]Velocity
}

Entity :: distinct u64
Entity_State :: enum {
    Dead,
    Alive,
}


Tag :: enum {
    Player,
    Human,
    AI,
    Monster,
    Particle,
    Object,
}
Tag_Bits :: bit_set[Tag]

Position :: struct {
    x, y, z: f32,
}
Rotation :: struct {
    x, y, z, w: f32,
}
Velocity :: struct {
    x, y, z: f32,
}
Vector3 :: struct {
    x, y, z: f32,
}

Density_Grid :: struct {
    occupency: [dynamic]f32,
}

Gpu_Particle :: struct {
    entity_id: u64,

    position: Position,
    velocity: Velocity,
}


Player :: struct {
    position: Position,
    rotations:Rotation,
    velocity: Velocity,
}
package ECS
import "core:sync"

ECS :: struct {
    entity_state: [dynamic]Entity_State,
    free_entities: [dynamic]Entity,
    next_entity: Entity,
    entity_capacity: int,
    tags: [dynamic]Tag_Bits,

    Transforms: #soa[dynamic]Transform,
}

Transform :: struct {
    #soa_split position: Vec3,
    #soa_split rotation: Rotation,
    #soa_split velocity: Vec3,
}

Entity :: distinct u32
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
}
Tag_Bits :: bit_set[Tag]
Rotation :: struct {
    x, y, z, w: f32,
}
Vec3 :: struct {
    x, y, z: f32,
}
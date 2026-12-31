package ECS

import "core:sync"
import tree64 "../Tree64"

World :: struct {
    entities: ECS,
    particles: Particle_ECS,
    objects: Object_ECS,
}


ECS :: struct {
    using EntityBookKeeping: Entity_Book_Keeping,
    tags: [dynamic]Tag_Bits,

    Transforms: #soa[dynamic]Transform,
}

Particle_ECS :: struct {
    using EntityBookKeeping: Entity_Book_Keeping,

    Transforms: #soa[dynamic]Particle_Transform,
}

Object_ECS :: struct {
    using EntityBookKeeping: Entity_Book_Keeping,

    Transforms: #soa[dynamic]Transform,

    Geometries: [dynamic]tree64.Geometry,
    geometry_storage: tree64.Storage,
}

Entity_Book_Keeping :: struct {
    entity_state: [dynamic]Entity_State,
    free_entities: [dynamic]Entity,
    next_entity: Entity,
    entity_capacity: int,
}

Transform :: struct {
    #soa_split position: Vec3,
    #soa_split rotation: Rotation,
    #soa_split velocity: Vec3,
}
Particle_Transform :: struct {
    #soa_split position: Vec3,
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
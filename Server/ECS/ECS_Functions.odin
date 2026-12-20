package ECS

import "core:sync"

grow_entity_storage :: proc(ecs: ^ECS) -> bool {
    new_capacity := 1024
    if ecs.entity_capacity > 0 {
        new_capacity = ecs.entity_capacity * 2
    }

    // Reserve all columns before exposing any new entity slots.
    if reserve(&ecs.entity_state, new_capacity) != nil do return false
    if reserve(&ecs.tags, new_capacity) != nil do return false
    if reserve(&ecs.Transforms, new_capacity) != nil do return false

    if resize(&ecs.entity_state, new_capacity) != nil do return false
    if resize(&ecs.tags, new_capacity) != nil do return false
    if resize(&ecs.Transforms, new_capacity) != nil do return false

    ecs.entity_capacity = new_capacity
    return true
}

create_entity :: proc(
    ecs: ^ECS,
    position: Vec3 = {},
    rotation: Rotation = {0, 0, 0, 1},
    velocity: Vec3 = {},
) -> (Entity, bool) {
    entity: Entity
    if len(ecs.free_entities) > 0 {
        entity = pop(&ecs.free_entities)
    } else {
        entity = ecs.next_entity
        if int(entity) >= ecs.entity_capacity {
            if !grow_entity_storage(ecs) do return {}, false
        }
        ecs.next_entity += 1
    }

    // Overwrite all component data, including when reusing a dead slot.
    id := int(entity)
    ecs.tags[id] = {}
    ecs.Transforms[id] = Transform{
        position = position,
        rotation = rotation,
        velocity = velocity,
    }
    ecs.entity_state[id] = .Alive
    return entity, true
}

destroy_entity :: proc(ecs: ^ECS, entity: Entity) {
    id := int(entity)
    assert(id >= 0 && id < len(ecs.entity_state), "Invalid entity ID")
    assert(ecs.entity_state[id] == .Alive, "Entity is already dead")

    ecs.entity_state[id] = .Dead
    ecs.tags[id] = {}
    append(&ecs.free_entities, entity)
}

add_tag :: proc(ecs: ^ECS, entity: Entity, tag: Tag) {
    id := int(entity)
    assert(id >= 0 && id < len(ecs.entity_state), "Invalid entity ID")
    assert(ecs.entity_state[id] == .Alive, "Entity is dead")
    ecs.tags[id] += {tag}
}

remove_tag :: proc(ecs: ^ECS, entity: Entity, tag: Tag) {
    id := int(entity)
    assert(id >= 0 && id < len(ecs.entity_state), "Invalid entity ID")
    assert(ecs.entity_state[id] == .Alive, "Entity is dead")
    ecs.tags[id] -= {tag}
}

has_tag :: proc(ecs: ^ECS, entity: Entity, tag: Tag) -> bool {
    id := int(entity)
    if id < 0 || id >= len(ecs.entity_state) do return false
    return ecs.entity_state[id] == .Alive && tag in ecs.tags[id]
}

// Call while ECS data is stable. Scene readers must use the same mutex.



Create_Particles :: proc(ecs: ^ECS, count: int) -> bool {

    if ecs == nil || count < 0 { return false }

    // Ensure sufficient entity storage before spawning.
    for ecs.entity_capacity < int(ecs.next_entity) + count {
        if !grow_entity_storage(ecs) {
            return false
        }
    }

    // Spawn particles in a 100 x 100 x 100 grid.
    for i in 0..<count {

        position := Vec3{ x = f32(i % 100), y = f32((i / 100) % 100), z = f32(i / 10_000), }
        // Create entity with default rotation and velocity.
        entity, ok := create_entity( ecs, position = position, )
        if !ok { return false }
        // Assign particle tag.
        add_tag(ecs, entity, .Particle)
    }

    return true
}
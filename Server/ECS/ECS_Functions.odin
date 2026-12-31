package ECS

import "core:sync"
import tree64 "../Tree64"

// Maximum number of entity slots supported by our u32 counter.
MAX_SLOTS :: int(~u32(0))


// ------------------------------------------------------------
// Entity management
// ------------------------------------------------------------

is_alive :: proc(
    ecs: ^Entity_Book_Keeping,
    entity: Entity,
) -> bool {

    return ecs != nil &&
           entity < ecs.next_entity &&
           ecs.entity_state[int(entity)] == .Alive
}


grow_entity_storage :: proc(
    ecs: ^$T,
    minimum: int = 0,
) -> bool
    where T == ECS || T == Particle_ECS || T == Object_ECS {

    if ecs == nil || minimum < 0 || minimum > MAX_SLOTS {
        return false
    }

    if ecs.entity_capacity == MAX_SLOTS do return false


    // Start at 1024 and double until sufficiently large.
    n := max(1024, ecs.entity_capacity * 2)

    for n < minimum do n *= 2

    n = min(n, MAX_SLOTS)


    // Reserve all arrays before exposing new entity slots.
    if reserve(&ecs.entity_state, n) != nil do return false
    if reserve(&ecs.Transforms, n) != nil do return false

    when T == ECS {

        if reserve(&ecs.tags, n) != nil do return false

    } else when T == Object_ECS {

        if reserve(&ecs.Geometries, n) != nil do return false
    }


    // Resize all arrays.
    if resize(&ecs.entity_state, n) != nil do return false
    if resize(&ecs.Transforms, n) != nil do return false

    when T == ECS {

        if resize(&ecs.tags, n) != nil do return false

    } else when T == Object_ECS {

        if resize(&ecs.Geometries, n) != nil do return false
    }


    ecs.entity_capacity = n

    return true
}


allocate_entity_id :: proc(
    ecs: ^$T,
) -> (Entity, bool) {

    if ecs == nil do return {}, false


    // Reuse a previously destroyed entity ID.
    if len(ecs.free_entities) > 0 {
        return pop(&ecs.free_entities), true
    }


    // Allocate a new entity ID.
    entity := ecs.next_entity

    if int(entity) >= ecs.entity_capacity {

        if !grow_entity_storage(ecs) {
            return {}, false
        }
    }

    ecs.next_entity += 1

    return entity, true
}


// ------------------------------------------------------------
// Entity creation
// ------------------------------------------------------------

create_entity :: proc(
    ecs: ^ECS,
    position: Vec3 = {},
    rotation: Rotation = {0, 0, 0, 1},
    velocity: Vec3 = {},
) -> (Entity, bool) {

    entity, ok := allocate_entity_id(ecs)

    if !ok do return {}, false

    id := int(entity)


    // Initialize entity data.
    ecs.tags[id] = {}

    ecs.Transforms[id] = Transform{
        position = position,
        rotation = rotation,
        velocity = velocity,
    }

    ecs.entity_state[id] = .Alive

    return entity, true
}


create_particle :: proc(
    ecs: ^Particle_ECS,
    position: Vec3 = {},
    velocity: Vec3 = {},
) -> (Entity, bool) {

    entity, ok := allocate_entity_id(ecs)

    if !ok do return {}, false

    id := int(entity)


    // Initialize particle data.
    ecs.Transforms[id] = Particle_Transform{
        position = position,
        velocity = velocity,
    }

    ecs.entity_state[id] = .Alive

    return entity, true
}


create_object :: proc(
    ecs: ^Object_ECS,
    position: Vec3 = {},
    rotation: Rotation = {0, 0, 0, 1},
    velocity: Vec3 = {},
) -> (Entity, bool) {

    entity, ok := allocate_entity_id(ecs)

    if !ok do return {}, false

    id := int(entity)


    // Initialize object transform.
    ecs.Transforms[id] = Transform{
        position = position,
        rotation = rotation,
        velocity = velocity,
    }


    // Initialize empty Tree64 geometry.
    ecs.Geometries[id] = {}

    ecs.entity_state[id] = .Alive

    return entity, true
}


// ------------------------------------------------------------
// Entity destruction
// ------------------------------------------------------------

destroy_entity :: proc(
    ecs: ^$T,
    entity: Entity,
) -> bool
    where T == ECS || T == Particle_ECS || T == Object_ECS {

    if !is_alive(ecs, entity) do return false


    // Ensure the free list can accept another entity ID.
    if len(ecs.free_entities) == cap(ecs.free_entities) {

        n := max(16, cap(ecs.free_entities) * 2)

        if reserve(&ecs.free_entities, n) != nil {
            return false
        }
    }

    id := int(entity)


    // Perform ECS-specific cleanup.
    when T == ECS {

        ecs.tags[id] = {}

    } else when T == Object_ECS {

        tree64.Destroy_Geometry(
            &ecs.geometry_storage,
            &ecs.Geometries[id],
        )
    }


    // Mark the entity as dead.
    ecs.entity_state[id] = .Dead


    // Make its ID available for reuse.
    append(&ecs.free_entities, entity)

    return true
}


// ------------------------------------------------------------
// Tag management
// ------------------------------------------------------------

add_tag :: proc(
    ecs: ^ECS,
    entity: Entity,
    tag: Tag,
) {

    if !is_alive(ecs, entity) do return

    ecs.tags[int(entity)] += {tag}
}


remove_tag :: proc(
    ecs: ^ECS,
    entity: Entity,
    tag: Tag,
) {

    if !is_alive(ecs, entity) do return

    ecs.tags[int(entity)] -= {tag}
}


has_tag :: proc(
    ecs: ^ECS,
    entity: Entity,
    tag: Tag,
) -> bool {

    return is_alive(ecs, entity) &&
           tag in ecs.tags[int(entity)]
}


// ------------------------------------------------------------
// Temporary particle testing
// ------------------------------------------------------------

Create_Particles :: proc(
    ecs: ^Particle_ECS,
    count: int,
) -> bool {

    if ecs == nil || count < 0 do return false


    // Account for existing reusable entity IDs.
    fresh := max(0, count - len(ecs.free_entities))

    if fresh > MAX_SLOTS - int(ecs.next_entity) {
        return false
    }

    needed := int(ecs.next_entity) + fresh


    // Allocate sufficient storage in advance.
    if needed > ecs.entity_capacity {

        if !grow_entity_storage(ecs, needed) {
            return false
        }
    }


    // Spawn particles in a 100 x 100 x 100 grid for 1M particles.
    for i in 0..<count {

        position := Vec3{
            x = f32(i % 100),
            y = f32((i / 100) % 100),
            z = f32(i / 10_000),
        }

        _, ok := create_particle(
            ecs,
            position = position,
        )

        if !ok do return false
    }

    return true
}


// ------------------------------------------------------------
// World destruction
// ------------------------------------------------------------

destroy_world :: proc(world: ^World) {

    if world == nil do return


    // Release common bookkeeping storage.
    bases := [3]^Entity_Book_Keeping{
        &world.entities,
        &world.particles,
        &world.objects,
    }

    for base in bases {

        delete(base.entity_state)
        delete(base.free_entities)
    }


    // Release normal entity storage.
    delete(world.entities.tags)
    delete(world.entities.Transforms)


    // Release particle storage.
    delete(world.particles.Transforms)


    // Release fused object storage.
    delete(world.objects.Transforms)
    delete(world.objects.Geometries)


    // Release all Tree64 memory pools.
    tree64.Destroy_Storage(
        &world.objects.geometry_storage,
    )


    // Reset the world.
    world^ = {}
}

package ECS

// Link against the CUDA Lib's import library.
foreign import cuda_api "../../Cuda/cuda_api.lib"

foreign cuda_api {
    cuda_upload_particles :: proc "c" ( particles: ^Gpu_Particle, count: i32, ) -> i32 ---
    cuda_allocate_particles :: proc "c" () ---
}

Build_GPU_Particles :: proc(ecs: ^ECS) -> [dynamic]Gpu_Particle {
    particles: [dynamic]Gpu_Particle

    // Reserve enough space for the maximum possible entities.
    _ = reserve(&particles, int(ecs.next_entity))

    for id in 0..<int(ecs.next_entity) {

        // Ignore dead entities.
        if ecs.entity_state[id] != .Alive {
            continue
        }

        // Only collect particles.
        if .Particle not_in ecs.tags[id] {
            continue
        }

        // Pack the ECS SoA components into one AoS struct.
        append(&particles, Gpu_Particle{
            entity_id = u64(id),
            position  = ecs.positions[id],
            velocity  = ecs.velocities[id],
        })
    }

    return particles
}

#include <cuda_runtime.h>
#include <cstdint>
#include <new>

// GPU memory AoS (Array of Structures) representation of a particle, Structs.
struct Vector3
{
    float x;
    float y;
    float z;
};

struct Gpu_Particle
{
    uint64_t entity_id;

    Vector3 position;
    Vector3 velocity;
};

// Static assertions to ensure the sizes and offsets of the structures are as expected.
static_assert(sizeof(float) == 4);
static_assert(sizeof(Vector3) == 12);
static_assert(sizeof(Gpu_Particle) == 32);

static_assert(offsetof(Gpu_Particle, position) == 8);
static_assert(offsetof(Gpu_Particle, velocity) == 20);
static_assert(sizeof(Gpu_Particle) == 32);

#define PARTICLE_CAPACITY 1'000'000

static Gpu_Particle* device_particles = nullptr;
static int particle_count = 0;


// =============================================
// ALLOCATION
// =============================================

extern "C" __declspec(dllexport)
void __cdecl cuda_allocate_particles()
{
    cudaMalloc(
        (void**)&device_particles,
        PARTICLE_CAPACITY * sizeof(Gpu_Particle)
    );
}

// =============================================
// UPLOAD
// =============================================

extern "C" __declspec(dllexport)
int __cdecl cuda_upload_particles( const Gpu_Particle* host_particles, int count)
{
    cudaMemcpy(
        device_particles,
        host_particles,
        count * sizeof(Gpu_Particle),
        cudaMemcpyHostToDevice
    );

    particle_count = count;
    return (int)cudaSuccess;
}
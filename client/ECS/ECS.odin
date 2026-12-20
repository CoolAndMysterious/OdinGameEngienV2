package Client_ECS
import "core:sync"

Scene :: struct {
    mutex: sync.Mutex,
    particles_dirty: bool,

    Particles:     #soa[dynamic]Scene_Particles,
}

Scene_Particles :: struct {
    #soa_split position: Vec3,
    entity: Entity,
    #soa_split velocity: Vec3,
}


Entity :: distinct u32
Vec3 :: struct {
    x, y, z: f32,
}
Rotation :: struct {
    x, y, z, w: f32,
}


Player :: struct {
    position: Vec3,
    rotations:Rotation,
    velocity: Vec3,
}

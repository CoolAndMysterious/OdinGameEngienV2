package renderer

import "core:fmt"
import sdl "vendor:sdl3"
import "core:os"
import ecs "../ECS"
import cecs "../Client_ECS"
import "vendor:cgltf"
import "core:strings"
import "core:sync"

Particle :: cecs.Scene_Particles
#assert(size_of(Particle) == 28)
MAX_PARTICLES :: 1_000_000
//Frag_Shader := #load("../../Shared/Shaders/Compiled/Fragment_Shader.frag.spv")

Load_Shader :: proc(
    r: ^Renderer,
    path: string,
    stage: sdl.GPUShaderStage,
    num_samplers: u32 = 0,
    num_storage_textures: u32 = 0,
    num_storage_buffers: u32 = 0,
    num_uniform_buffers: u32 = 0,
) -> ^sdl.GPUShader {

    code, err := os.read_entire_file(path, context.allocator)

    if err != nil {
        fmt.println("Shader file loading failed:", path, err)
        return nil
    }

    defer delete(code)

    info := sdl.GPUShaderCreateInfo{
        code_size            = len(code),
        code                 = raw_data(code),
        entrypoint           = "main",
        format               = {.SPIRV},
        stage                = stage,
        num_samplers         = num_samplers,
        num_storage_textures = num_storage_textures,
        num_storage_buffers  = num_storage_buffers,
        num_uniform_buffers  = num_uniform_buffers,
    }

    shader := sdl.CreateGPUShader(r.gpu, info)

    if shader == nil {
        fmt.println("Shader creation failed:", sdl.GetError())
    }

    return shader
}

Create_Particle_Pipeline :: proc(r: ^Renderer) -> bool {

    // Load shaders.
    dir :: "Shared/Shaders/Compiled/"

    vert := Load_Shader(
        r,
        dir + "Vertex_Shader.vert.spv",
        .VERTEX,
        num_uniform_buffers = 1,
    )

    if vert == nil do return false
    defer sdl.ReleaseGPUShader(r.gpu, vert)

    frag := Load_Shader(
        r,
        dir + "Fragment_Shader.frag.spv",
        .FRAGMENT,
    )

    if frag == nil do return false
    defer sdl.ReleaseGPUShader(r.gpu, frag)


    // Describe particle buffer.
    buffer := sdl.GPUVertexBufferDescription{
        slot       = 0,
        pitch      = size_of(Particle),
        input_rate = .INSTANCE,
    }


    // Describe particle attributes.
    attrs := [3]sdl.GPUVertexAttribute{
        {
            location    = 0,
            buffer_slot = 0,
            format      = .FLOAT3,
            offset      = u32(offset_of(Particle, position)),
        },
        {
            location    = 1,
            buffer_slot = 0,
            format      = .UINT,
            offset      = u32(offset_of(Particle, entity)),
        },
        {
            location    = 2,
            buffer_slot = 0,
            format      = .FLOAT3,
            offset      = u32(offset_of(Particle, velocity)),
        },
    }


    // Describe output format.
    target := sdl.GPUColorTargetDescription{
        format = sdl.GetGPUSwapchainTextureFormat( r.gpu, r.window, ),
    }


    // Configure pipeline.
    info: sdl.GPUGraphicsPipelineCreateInfo

    info.vertex_shader   = vert
    info.fragment_shader = frag

    info.vertex_input_state = {
        vertex_buffer_descriptions = &buffer,
        num_vertex_buffers = 1,

        vertex_attributes = &attrs[0],
        num_vertex_attributes = 3,
    }

    info.primitive_type = .TRIANGLESTRIP

    info.rasterizer_state = {
        fill_mode         = .FILL,
        cull_mode         = .NONE,
        enable_depth_clip = true,
    }

    info.target_info = {
        color_target_descriptions = &target,
        num_color_targets = 1,
    }


    // Create pipeline.
    r.pipeline = sdl.CreateGPUGraphicsPipeline( r.gpu, info, )

    if r.pipeline == nil {
        fmt.println("Particle pipeline failed:", sdl.GetError())
        return false
    }

    return true
}


Create_Particle_Buffers :: proc(r: ^Renderer) -> bool {

    bytes := u32(MAX_PARTICLES * size_of(Particle))

    // Create the GPU vertex buffer.
    r.vertex_buffer = sdl.CreateGPUBuffer(r.gpu, {
        usage = {.VERTEX},
        size  = bytes,
    })

    if r.vertex_buffer == nil do return false

    // Create the CPU-accessible transfer buffer.
    r.particle_upload = sdl.CreateGPUTransferBuffer(r.gpu, {
        usage = .UPLOAD,
        size  = bytes,
    })

    return r.particle_upload != nil
}

Upload_Particles :: proc( r: ^Renderer, scene: ^cecs.Scene, ) -> bool {

    // Access the scene without blocking the renderer.
    if !sync.mutex_try_lock(&scene.mutex) do return true
    defer sync.mutex_unlock(&scene.mutex)

    // Nothing has changed.
    if !scene.particles_dirty do return true

    count := len(scene.Particles)

    if count > MAX_PARTICLES {
        fmt.println("Particle buffer capacity exceeded:", count)
        return false
    }

    if count == 0 {
        r.particle_count = 0
        scene.particles_dirty = false
        return true
    }

    // Map the transfer buffer.
    mapped := sdl.MapGPUTransferBuffer(
        r.gpu,
        r.particle_upload,
        true,
    )

    if mapped == nil {
        fmt.println("Particle mapping failed:", sdl.GetError())
        return false
    }

    // Convert SoA directly into AoS.
    dst := cast([^]Particle) mapped

    copy(dst[:count], scene.Particles[:])

    // Finish writing to the transfer buffer.
    sdl.UnmapGPUTransferBuffer(r.gpu, r.particle_upload)

    // Acquire a GPU command buffer.
    cmd := sdl.AcquireGPUCommandBuffer(r.gpu)

    if cmd == nil {
        fmt.println("Upload command failed:", sdl.GetError())
        return false
    }

    // Begin a copy pass.
    pass := sdl.BeginGPUCopyPass(cmd)

    if pass == nil {
        fmt.println("Copy pass failed:", sdl.GetError())
        _ = sdl.CancelGPUCommandBuffer(cmd)
        return false
    }

    // Copy the transfer buffer into the GPU vertex buffer.
    sdl.UploadToGPUBuffer(
        pass,
        {
            transfer_buffer = r.particle_upload,
        },
        {
            buffer = r.vertex_buffer,
            size   = u32(count * size_of(Particle)),
        },
        true,
    )

    sdl.EndGPUCopyPass(pass)

    // Submit the upload commands.
    if !sdl.SubmitGPUCommandBuffer(cmd) {
        fmt.println("Particle upload failed:", sdl.GetError())
        return false
    }

    r.particle_count = u32(count)
    scene.particles_dirty = false

    fmt.println("Particle upload submitted:", count)

    return true
}
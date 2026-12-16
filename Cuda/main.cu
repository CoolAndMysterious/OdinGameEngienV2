
#include <cstdio>
#include <cuda_runtime.h>

// This function runs on the GPU.
__global__ void initialize_array(int* array, int count)
{
    int index = blockIdx.x * blockDim.x + threadIdx.x;

    if (index < count)
    {
        array[index] = index * 10;
    }
}

int main()
{
    const int N = 10;

    // CPU array.
    int host_array[N] = {};

    // GPU array pointer.
    int* device_array = nullptr;

    // Allocate memory on the GPU.
    cudaMalloc((void**)&device_array, N * sizeof(int));

    // Launch GPU threads.
    initialize_array<<<1, 256>>>(device_array, N);

    // Wait for GPU to finish.
    cudaDeviceSynchronize();

    // Copy GPU array back to CPU.
    cudaMemcpy( host_array, device_array, N * sizeof(int), cudaMemcpyDeviceToHost );

    // Print results.
    for (int i = 0; i < N; i++)
    {
        printf("%d ", host_array[i]);
    }

    printf("\n");

    // Free GPU memory.
    cudaFree(device_array);

    return 0;
}

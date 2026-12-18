@echo off
cd /d "U:\Odin Projects\OdinGameEngienV2\Cuda"
nvcc -std=c++20 -arch=sm_86 -shared cuda_api.cu -o cuda_api.dll

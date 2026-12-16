@echo off
cd /d "U:\Odin Projects\OdinGameEngienV2\Cuda"
nvcc -arch=sm_86 main.cu -o main.exe

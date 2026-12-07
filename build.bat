@echo off
REM ===================================================================
REM Build Script for Super Mario Bros (COAL Semester Project)
REM Target: 16-bit DOS Real Mode (.COM format)
REM Assembler: NASM inside DOSBox
REM ===================================================================

echo Assembling MARIO.ASM with NASM...
nasm\nasm.exe -f bin mario.asm -o mario.com

if errorlevel 1 goto error
echo.
echo Build Successful! Generated MARIO.COM
echo Type MARIO to play.
goto end

:error
echo.
echo [ERROR] Assembly failed. Please check errors above.

:end

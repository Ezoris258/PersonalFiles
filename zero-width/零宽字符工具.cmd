@echo off
rem 零宽字符工具：双击打开图形界面（pythonw 启动，不弹控制台）
where python >nul 2>nul
if errorlevel 1 goto nopython
start "" pythonw "%~dp0zwcodec.py" gui
exit /b 0
:nopython
echo 没有找到 Python，请先安装 Python 3 并勾选 Add Python to PATH。
pause

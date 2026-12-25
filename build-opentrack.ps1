# Build opentrack (master) with the neuralnet tracker, x64.
# Requires: Git, Python 3, Visual Studio 2022+ (or Build Tools) with the C++ desktop workload.
# Everything goes into $Root. Untested script, derived from opentrack's CI workflow.
# -Source: existing opentrack checkout (used by CI). Empty = clone upstream into $Root.
param([string]$Root = 'C:\dev\ot', [string]$Source = '')

$ErrorActionPreference = 'Stop'
$QtVer = '6.10.3'
$CvVer = '4.12.0'
$OrtVer = '1.23.2'

function Check($what) { if ($LASTEXITCODE -ne 0) { throw "$what failed (exit $LASTEXITCODE)" } }

# MSVC environment (also provides cmake and ninja)
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vs) { throw 'Visual Studio with C++ tools not found' }
& "$vs\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation

New-Item -ItemType Directory -Force $Root | Out-Null
Set-Location $Root

# Qt
$qt = "$Root\Qt\$QtVer\msvc2022_64"
if (-not (Test-Path $qt)) {
    python -m pip install --upgrade aqtinstall; Check 'pip'
    python -m aqt install-qt windows desktop $QtVer win64_msvc2022_64 -m qtserialport qtmultimedia qtimageformats -O "$Root\Qt"; Check 'Qt install'
}

# OpenCV, static libs
if (-not (Test-Path "$Root\opencv-install\OpenCVConfig.cmake")) {
    if (-not (Test-Path opencv)) { git clone --depth 1 --branch $CvVer https://github.com/opencv/opencv; Check 'clone opencv' }
    cmake -G Ninja -S opencv -B opencv-build -DCMAKE_BUILD_TYPE=Release "-DCMAKE_INSTALL_PREFIX=$Root\opencv-install" `
        "-DBUILD_LIST=core,imgcodecs,imgproc,video,videoio,calib3d,highgui" `
        -DBUILD_SHARED_LIBS=OFF -DWITH_PROTOBUF=OFF -DWITH_ADE=OFF -DWITH_QUIRC=OFF -DBUILD_WITH_STATIC_CRT=OFF -DBUILD_TESTS=OFF -DBUILD_PERF_TESTS=OFF -DBUILD_EXAMPLES=OFF; Check 'configure opencv'
    cmake --build opencv-build --target install; Check 'build opencv'
}

# ONNX Runtime (needed by the neuralnet tracker)
$ort = "$Root\onnxruntime-win-x64-$OrtVer"
if (-not (Test-Path $ort)) {
    curl.exe -fL -o ort.zip "https://github.com/microsoft/onnxruntime/releases/download/v$OrtVer/onnxruntime-win-x64-$OrtVer.zip"; Check 'download onnxruntime'
    Expand-Archive ort.zip -DestinationPath $Root
}

# opentrack
if (-not $Source) {
    $Source = "$Root\opentrack"
    if (-not (Test-Path $Source)) { git clone --recursive https://github.com/opentrack/opentrack $Source; Check 'clone opentrack' }
}
# OpenCV's top-level config may not recognise a newer MSVC and then silently reports "not found",
# so point CMake straight at the config next to the built libraries.
$cvCfg = Get-ChildItem "$Root\opencv-install" -Recurse -Filter OpenCVConfig.cmake |
    Where-Object { $_.DirectoryName -like '*staticlib*' } | Select-Object -First 1
if (-not $cvCfg) { throw 'static OpenCVConfig.cmake not found' }
$cvDir = $cvCfg.DirectoryName
Write-Host "OpenCV_DIR = $cvDir"

# Empty user config: stops opentrack from auto-loading sdk-paths-<user>@... (the CI account name matches one)
$userCfg = "$Root\userconfig.cmake" -replace '\\','/'
Set-Content $userCfg '# intentionally empty'
cmake -G Ninja -S $Source "-DOPENTRACK_USERCONFIG=$userCfg" -B opentrack-build -DCMAKE_BUILD_TYPE=Release `
    "-DQt6_DIR=$qt\lib\cmake\Qt6" "-DOpenCV_DIR=$cvDir" -DOpenCV_STATIC=ON "-DONNXRuntime_DIR=$ort"; Check 'configure opentrack'
cmake --build opentrack-build --target install; Check 'build opentrack'
if (-not (Test-Path 'opentrack-build\install\modules\opentrack-tracker-neuralnet.dll')) { throw 'neuralnet tracker was not built' }

Write-Host "Done: $Root\opentrack-build\install\opentrack.exe"

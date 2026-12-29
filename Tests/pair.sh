#!/bin/bash
set -euo pipefail
dir=$(mktemp -d)
cp Windows/{Link,Discovery,AndroidUsb}.cs Tests/PairCheck.cs "$dir/"
javac -d "$dir" Android/Wire.java Tests/AndroidPeer.java
cd "$dir"
cat > Probe.csproj <<'EOF'
<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net10.0</TargetFramework><OutputType>Exe</OutputType><Nullable>enable</Nullable><ImplicitUsings>enable</ImplicitUsings><DefineConstants>CABLE_LAB</DefineConstants></PropertyGroup></Project>
EOF
dotnet build -v:q
java ua.camero.studio.AndroidPeer &
peer=$!
trap 'kill "$peer" 2>/dev/null || true' EXIT
dotnet run --no-build
wait "$peer"

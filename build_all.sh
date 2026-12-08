#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

export THEOS=/Users/tlsf/theos

echo "=========================================="
echo "1/2 构建 Rootless 版本 (iphoneos-arm64)"
echo "=========================================="
rm -rf .theos/obj
make clean >/dev/null 2>&1 || true
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless

echo "=========================================="
echo "2/2 构建 RootHide 版本 (iphoneos-arm64e)"
echo "=========================================="
rm -rf .theos/obj
make clean >/dev/null 2>&1 || true
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=roothide

echo "=========================================="
echo "构建完成！产物列表："
ls -lh "${SCRIPT_DIR}/packages"

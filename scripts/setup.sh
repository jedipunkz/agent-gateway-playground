#!/usr/bin/env bash
# agentgateway のリリースバイナリを取得 (sha256 検証付き) し、Go のコンポーネントを bin/ にビルドする。
set -euo pipefail

VERSION=v1.7.0
cd "$(dirname "$0")/.."
mkdir -p bin

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'; }

if [ "$(bin/agentgateway -V 2>/dev/null || true)" != "${VERSION#v}" ]; then
  os=$(uname -s | tr '[:upper:]' '[:lower:]')
  case $(uname -m) in
    x86_64 | amd64) arch=amd64 ;;
    aarch64 | arm64) arch=arm64 ;;
    *) echo "unsupported arch: $(uname -m)" >&2; exit 1 ;;
  esac
  asset=agentgateway-$os-$arch
  base=https://github.com/agentgateway/agentgateway/releases/download/$VERSION
  curl -fsSL -o "bin/$asset" "$base/$asset"
  want=$(curl -fsSL "$base/$asset.sha256" | awk '{print $1}')
  got=$(sha256 "bin/$asset")
  if [ "$want" != "$got" ]; then
    echo "checksum mismatch for $asset: want $want got $got" >&2
    rm "bin/$asset"
    exit 1
  fi
  mv "bin/$asset" bin/agentgateway
  chmod +x bin/agentgateway
fi

go build -o bin/ ./cmd/...
bin/agentgateway -V

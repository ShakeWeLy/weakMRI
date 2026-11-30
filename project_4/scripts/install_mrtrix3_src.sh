#!/usr/bin/env bash
# 在服务器上从源码编译 MRtrix3（不用 conda / docker）
# 用法: bash install_mrtrix3_src.sh
# 安装位置: ${PREFIX}（默认 ~/software/mrtrix3），可执行文件在 ${PREFIX}/bin
# 运行结束后，把下面两行加入 run_081026_full.sh 运行环境（或设 MRTRIX_BIN）:
#   export MRTRIX_BIN=~/software/mrtrix3/bin
set -euo pipefail

PREFIX="${PREFIX:-${HOME}/software}"
SRC="${PREFIX}/src"
MRTRIX_DIR="${PREFIX}/mrtrix3"
EIGEN_VER="3.4.0"
EIGEN_DIR="${PREFIX}/eigen-${EIGEN_VER}"
JOBS="${JOBS:-8}"

log() { echo "[$(date '+%F %T')] $*"; }

# ---- 编译器（服务器 module: gcc/14.2 或 gcc/10.3）----
# 编译和链接必须使用同一套 GCC，否则会出现 __cxa_call_terminate 等未定义引用。
# 清空 module，只加载 gcc/14.2，并去掉 PATH 中的 gcc-10 目录（服务器 PATH 里原本有 gcc-10.3）。
if command -v module >/dev/null 2>&1; then
  module purge
  module load gcc/14.2 || { echo "ERROR: 无法加载 gcc/14.2" >&2; exit 1; }
fi
PATH="$(echo "${PATH}" | tr ':' '\n' | grep -v 'gcc-10' | paste -sd: -)"
command -v g++ >/dev/null 2>&1 || { echo "ERROR: 找不到 g++" >&2; exit 1; }
command -v git >/dev/null 2>&1 || { echo "ERROR: 找不到 git" >&2; exit 1; }
export CC="$(command -v gcc)" CXX="$(command -v g++)"
log "g++: $(g++ --version | head -1)"
log "ld:  $(command -v ld)"
if ! g++ --version | head -1 | grep -q ' 14\.'; then
  echo "ERROR: g++ 不是 14.x 版本，请检查 module 设置" >&2; exit 1
fi

mkdir -p "${SRC}"

# ---- Eigen 头文件（若系统没有 eigen3 则下载到本地前缀）----
if [ -d /usr/include/eigen3 ]; then
  EIGEN_INC=/usr/include/eigen3
  log "使用系统 Eigen: ${EIGEN_INC}"
else
  if [ ! -d "${EIGEN_DIR}" ]; then
    log "下载 Eigen ${EIGEN_VER}"
    cd "${SRC}"
    curl -L -o "eigen-${EIGEN_VER}.tar.gz" \
      "https://gitlab.com/libeigen/eigen/-/archive/${EIGEN_VER}/eigen-${EIGEN_VER}.tar.gz"
    tar -xzf "eigen-${EIGEN_VER}.tar.gz" -C "${PREFIX}"
  fi
  EIGEN_INC="${EIGEN_DIR}"
  log "使用本地 Eigen: ${EIGEN_INC}"
fi

# ---- 获取 MRtrix3 源码 ----
if [ ! -d "${MRTRIX_DIR}/.git" ]; then
  log "克隆 MRtrix3"
  git clone --depth 1 https://github.com/MRtrix3/mrtrix3.git "${MRTRIX_DIR}"
else
  log "已存在源码，更新"
  git -C "${MRTRIX_DIR}" pull --ff-only || log "WARN: git pull 失败，使用现有源码"
fi

# ---- 配置与编译（-nogui 不编译 mrview 图形界面，服务器上不需要 Qt）----
cd "${MRTRIX_DIR}"
export EIGEN_CFLAGS="-isystem ${EIGEN_INC}"
export CPPFLAGS="-I${EIGEN_INC} ${CPPFLAGS:-}"
export CXXFLAGS="-I${EIGEN_INC} ${CXXFLAGS:-}"
log "configure (-nogui)"
./configure -nogui
log "build（不带并行参数，MRtrix3 的 build 脚本不支持 -j）"
./build

# ---- 检查 ----
if [ -x "${MRTRIX_DIR}/bin/mrconvert" ] && [ -x "${MRTRIX_DIR}/bin/dwi2fod" ]; then
  log "编译成功: ${MRTRIX_DIR}/bin"
  "${MRTRIX_DIR}/bin/mrconvert" -version | head -1 || true
  echo "请执行: export MRTRIX_BIN=${MRTRIX_DIR}/bin"
else
  echo "ERROR: 编译结束但 mrconvert/dwi2fod 不存在，请检查上面的输出" >&2
  exit 1
fi

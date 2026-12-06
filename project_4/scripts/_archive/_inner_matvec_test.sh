#!/usr/bin/env bash
set -euo pipefail
cd /opt/out/dwi/align_aw
echo "--- A: 3x4 style (3dAllineate -1Dmatrix_save) ---"
head -2 dwi2t1_refine.aff12.1D | cat
echo "--- B: one-line 12 ---"
cat _identity.aff12.1D 2>/dev/null || printf "1 0 0 0  0 1 0 0  0 0 1 0\n" > _identity.aff12.1D && cat _identity.aff12.1D
echo "--- test cat_matvec B B ---"
cat_matvec -ONELINE _identity.aff12.1D _identity.aff12.1D || echo "FAILED: cat_matvec B B"
echo "--- test cat_matvec A A ---"
cat_matvec -ONELINE dwi2t1_refine.aff12.1D dwi2t1_refine.aff12.1D || echo "FAILED: cat_matvec A A"
echo "--- test cat_matvec A B ---"
cat_matvec -ONELINE dwi2t1_refine.aff12.1D _identity.aff12.1D || echo "FAILED: cat_matvec A B"
echo OK

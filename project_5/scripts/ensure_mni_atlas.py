#!/usr/bin/env python3
"""下载/缓存 MNI152 2mm 模板到 project_5/atlas（供 AFNI -tlrc_base）。"""
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "atlas" / "MNI152_T1_2mm.nii.gz"


def main() -> None:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    if OUT.is_file() and OUT.stat().st_size > 1_000_000:
        print(f"OK: {OUT}")
        return
    from nilearn.datasets import load_mni152_template

    img = load_mni152_template(resolution=2)
    img.to_filename(str(OUT))
    print(f"Wrote {OUT} shape={img.shape} zooms={img.header.get_zooms()[:3]}")


if __name__ == "__main__":
    main()
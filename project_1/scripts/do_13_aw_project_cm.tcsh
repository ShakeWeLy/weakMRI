#!/bin/tcsh
# AW: same as do_13_aw_project.tcsh, but with -align_centers_meth cm.

set subj           = $1
set ses            = $2

set dir_inroot     = ${PWD:h}
set dir_log        = ${dir_inroot}/logs
set dir_ref        = ${dir_inroot}/atlas/NMT_v2.0_sym/NMT_v2.0_sym_05mm

set dir_basic      = ${dir_inroot}/data
set dir_aw         = ${dir_inroot}/derivatives/data_13_aw_cm

set sdir_basic     = ${dir_basic}/${subj}/${ses}
set sdir_anat      = ${sdir_basic}/anat
set sdir_aw        = ${dir_aw}/${subj}/${ses}

set anat_orig    = ${sdir_anat}/${subj}*T1w*.nii.gz
set anat_orig_ab = ${subj}_anat

set ref_base     = ${dir_ref}/NMT_v2.0_sym_05mm_SS.nii.gz
set ref_base_ab  = NMT2

set ref_atl      = ( ${dir_ref}/CHARM_in_NMT_v2.0_sym_05mm.nii.gz     \
                     ${dir_ref}/D99_atlas_in_NMT_v2.0_sym_05mm.nii.gz )
set ref_atl_ab   = ( CHARM D99 )

set ref_seg      = ${dir_ref}/NMT_v2.0_sym_05mm_segmentation.nii.gz
set ref_seg_ab   = SEG

set ref_mask     = ${dir_ref}/NMT_v2.0_sym_05mm_brainmask.nii.gz
set ref_mask_ab  = MASK

set nthr_avail = `afni_system_check.py -disp_num_cpu`
set nthr_using = `afni_check_omp`

echo "++ INFO: Using ${nthr_avail} of available ${nthr_using} threads"
echo "++ Input : ${anat_orig}"
echo "++ Output: ${sdir_aw}"
echo "++ Align : -align_centers_meth cm"

\mkdir -p ${dir_log}
\mkdir -p ${sdir_aw}

time @animal_warper                                 \
    -echo                                           \
    -input            ${anat_orig}                  \
    -input_abbrev     ${anat_orig_ab}               \
    -base             ${ref_base}                   \
    -base_abbrev      ${ref_base_ab}                \
    -atlas_followers  ${ref_atl}                    \
    -atlas_abbrevs    ${ref_atl_ab}                 \
    -seg_followers    ${ref_seg}                    \
    -seg_abbrevs      ${ref_seg_ab}                 \
    -skullstrip       ${ref_mask}                   \
    -align_centers_meth cm                          \
    -outdir           ${sdir_aw}                    \
    -ok_to_exist

echo "++ FINISHED AW"

exit 0

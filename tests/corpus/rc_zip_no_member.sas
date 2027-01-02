/* FEAT-filenamezip (GH#139): INFILE on a ZIP fileref with neither MEMBER=
   nor ref(member). Real SAS 9.4M9 (sasrun 2026-12-31): "ERROR: Insufficient
   authorization to access <path>/zip_main.zip." and the step stops.
   expect-rc: 1 */
filename z zip "tests/corpus/includes/zip_main.zip";
data _null_; infile z; input; put "not reached"; run;

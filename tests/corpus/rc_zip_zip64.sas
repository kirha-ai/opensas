/* FEAT-filenamezip (GH#139): a Zip64 archive (its directory defers the
   sizes to a Zip64 extra field) is DETECTED and refused, never read with
   32-bit sizes. Real SAS reads Zip64; opensas does not yet: a named gap.
   expect-rc: 2 */
filename g zip "tests/corpus/includes/zip_zip64.zip";
data _null_; infile g(a.csv); input; put _infile_; run;

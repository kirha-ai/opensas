/* FEAT-filenamezip (GH#139): FILENAME ZIP options real SAS 9.4M9 accepts
   (sasrun 2026-12-31: RECFM=N/F, TERMSTR=, ENCODING=, COMPRESSION=, DEBUG,
   GZIP, FILEEXT all assign the fileref) and opensas does not implement are a
   named gap; the fileref is not assigned.
   expect-rc: 2 */
filename g zip "tests/corpus/includes/zip_main.zip" gzip;

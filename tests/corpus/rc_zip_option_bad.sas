/* FEAT-filenamezip (GH#139): an option the ZIP access method does not have.
   Real SAS 9.4M9 (sasrun 2026-12-31), `filename zo zip "…" compress=9;`:
   "ERROR 23-2: Invalid option name compress." and "ERROR: Error in the
   FILENAME statement." (BLOCKSIZE= and a typo alike). A user error.
   expect-rc: 1 */
filename g zip "tests/corpus/includes/zip_main.zip" compress=9;

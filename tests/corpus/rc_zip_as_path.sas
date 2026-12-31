/* FEAT-filenamezip (GH#139): a ZIP fileref is read through INFILE, the
   directory functions and FCOPY only. Any other reader of a fileref-as-a-file
   (here %INCLUDE, which real SAS can run from a ZIP member) is a named gap
   rather than a read of the archive bytes as text.
   expect-rc: 2 */
filename g zip "tests/corpus/includes/zip_main.zip" member="a.csv";
%include g;

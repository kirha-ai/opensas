/* FEAT-filenamezip (GH#139): the ZIP access method is implemented for
   READING. FILE on a ZIP fileref (real SAS writes the member) is a named gap.
   expect-rc: 2 */
filename zw zip "tests/corpus/includes/zip_never_written.zip" member="a.csv";
data _null_; file zw; put "x,y"; run;

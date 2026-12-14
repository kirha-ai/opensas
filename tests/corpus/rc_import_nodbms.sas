/* expect-rc: 1
   Without DBMS=, an extension SAS does not know is an error: no data set is
   made, even though the file holds readable comma-delimited text. */
data _null_; put "before"; run;
proc import datafile="tests/corpus/includes/import_ext.parquet" out=p replace; run;
data _null_; put "after"; run;

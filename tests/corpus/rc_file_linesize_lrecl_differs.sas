/* BUG-datefnshift: SAS merges the options of every FILE statement naming a
   file; opensas applies LRECL= per statement. With LINESIZE= the records
   would be cut differently, so FILE statements that disagree on LRECL= are
   a loud gap. expect-rc: 2 */
data _null_;
  file ".zig-cache/rc_file_linesize_lrecl_differs.txt" lrecl=10;
  put 'xyz';
  file ".zig-cache/rc_file_linesize_lrecl_differs.txt" ls=20;
  put 'abcdefghijklmnop';
run;

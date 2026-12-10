/* BUG-putfilemore: a FILE target that cannot be written is an ERROR, never a
   silently missing file.
   expect-rc: 1 */
data _null_;
  file "/nonexistent_opensas_dir/out.txt";
  put 'lost';
run;

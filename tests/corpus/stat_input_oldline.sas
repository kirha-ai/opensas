/* expect-rc: 1
 * STAT-INPUT-001: a backward `#n` to a record that already left the INPUT
 * buffer (N = the largest #n of the statement; no INFILE N=) is a SAS ERROR
 * that stops the step. Real SAS 9.4 (2026-11-29): `input x / y #1 z;` logs
 * "ERROR: Old line 39 wanted but SAS is at line 40." and writes 0
 * observations (opensas names data-record numbers, not log lines). It used
 * to re-read record 1 silently (x=1 y=34 z=1). The same run read
 * `input #2 y #1 x;` and `input x / y #2 z;` normally: those are pinned in
 * stat_input_pointer_hash.sas. Invented data. */
data p1;
  input x / y #1 z;
  put 'H1 ' x= y= z=;
datalines;
1 2
3 4
;
run;

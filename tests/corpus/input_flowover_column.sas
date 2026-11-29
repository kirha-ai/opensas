/* BUG-flowovercolumn + NOTE-flowovernote (Language Reference: Concepts p.171):
   FLOWOVER — the DEFAULT short-record mode — flows for LIST input when a
   DATALINES record runs out of values. STAT-INPUT-001 corrected the COLUMN and
   FORMATTED cases with real SAS 9.4 (2026-11-29): DATALINES records are
   80-column card images, so `b $ 3-4` / `b $2.` past the text of `AB` read
   BLANKS from the padding — no new line, two observations (n=1 b blank, n=2
   reads CDEFGH: b=EF). The earlier expected flowed (one observation, b=EF /
   b=CD), which was never verified. The flow rule for EXTERNAL files (a field
   that does not fit goes to column 1 of the next record) is pinned by
   stat_input_pointer.sas. SHORT: a field that starts inside the record and
   ends past its text reads short, no flow. `b $char2.` prints the blank value
   at its full width so the line is comparable. */
data _null_;
  input a $ 1-2 b $ 3-4;
  put 'COLUMN    n=' _n_ ' a=[' a '] b=[' b $char2. ']';
datalines;
AB
CDEFGH
;
run;
data _null_;
  input a $2. b $2.;
  put 'FORMATTED n=' _n_ ' a=[' a '] b=[' b $char2. ']';
datalines;
AB
CDEFGH
;
run;
data _null_;
  input a $ b $;
  put 'LIST      n=' _n_ ' a=[' a '] b=[' b ']';
datalines;
AB
CDEFGH
;
run;
data _null_;
  input a $ 1-2 b $ 2-4;
  put 'SHORT     n=' _n_ ' a=[' a '] b=[' b ']';
datalines;
AB
CDEFGH
;
run;

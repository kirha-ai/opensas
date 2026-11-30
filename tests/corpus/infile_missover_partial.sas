/* BUG-missovertruncover-partial (doc-finder tick154): a short record that ends
   MID-FIELD. SAS 9.4: TRUNCOVER keeps the truncated partial value; MISSOVER does
   not accept a partially-read field — that variable is set to MISSING. The three
   records exercise: full line, partial char field (+ absent numeric), partial
   numeric field. (no PHI)
   STAT-INPUT-001 corrected the MISSOVER table with real SAS 9.4 (2026-11-29):
   DATALINES records are 80-column card images, so `99BO` / `55CAROLINE9` do
   NOT end mid-field there — MISSOVER reads BO and 9 exactly as TRUNCOVER (SAS
   listing: `99 BO .` and `55 CAROLINE 9` in both tables). The MISSOVER
   partial-field rule itself holds for EXTERNAL files and is pinned by
   stat_input_pointer.sas. */
data mo;
  infile datalines missover;
  input @1 id 2. @3 name $8. @11 score 3.;
datalines;
42ALICE   100
99BO
55CAROLINE9
;
run;
proc print data=mo noobs; run;

data tc;
  infile datalines truncover;
  input @1 id 2. @3 name $8. @11 score 3.;
datalines;
42ALICE   100
99BO
55CAROLINE9
;
run;
proc print data=tc noobs; run;

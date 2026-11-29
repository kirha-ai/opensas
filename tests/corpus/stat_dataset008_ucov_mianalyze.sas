/* expect-rc: 1
 * STAT-DATASET-008: SAS 9.4 stops PROC MIANALYZE on a TYPE=UCOV member
 * without a STDERR statement ("The input TYPE=UCOV data set is not a valid
 * data set without specifying variables for standard errors in the STDERR
 * statement."). Invented data.
 */
data u(type=ucov);
 length _type_ $8 _name_ $8;
 input _type_ $ _name_ $ x;
 datalines;
UCOV x 2
N . 5
;
proc mianalyze data=u; modeleffects x; run;

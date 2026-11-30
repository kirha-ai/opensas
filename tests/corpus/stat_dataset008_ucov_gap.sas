/* expect-rc: 2
 * STAT-DATASET-008: TYPE=UCOV (S154 p. 10893) is accepted by ACECLUS, CALIS,
 * CANCORR, FACTOR, PRINCOMP and VARCLUS (Table A.1); PRINCOMP NOINT COV
 * OUTSTAT= writes it (Table A.2). Those readers/the writer belong to their
 * procedure tickets; until then a TYPE=UCOV member must fail visibly (D-009
 * gap), never be analysed as raw rows. Invented data.
 */
data u(type=ucov);
 length _type_ $8 _name_ $8;
 input _type_ $ _name_ $ x y;
 datalines;
UCOV x 10 4
UCOV y 4 8
N . 12 12
;
proc factor data=u; run;

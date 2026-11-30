/* expect-rc: 2
 * STAT-DATASET-007: TYPE=UCORR input (S154 p. 10893) is read by every
 * procedure that reads TYPE=CORR (except CANDISC, DISCRIM, STEPDISC). PROC
 * REG reads TYPE=CORR/COV/SSCP (STAT-REG-001) but not UCORR yet, so it must
 * fail visibly (D-009 gap), never fit the UCORR rows as raw observations.
 * Invented data.
 */
data uc(type=ucorr);
  input _type_ $ _name_ $ x y z;
  datalines;
USTD . 2.1 3.1 1.2
N . 5 5 5
UCORR x 1 0.9 0.5
UCORR y 0.9 1 0.4
UCORR z 0.5 0.4 1
;
proc reg data=uc; model y=x; run; quit;

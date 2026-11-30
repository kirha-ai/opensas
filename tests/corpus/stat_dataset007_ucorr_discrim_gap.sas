/* expect-rc: 2
 * STAT-DATASET-007: S154 p. 10893 excludes CANDISC, DISCRIM and STEPDISC from
 * the TYPE=UCORR readers. opensas stops visibly (D-009 gap: typed input not
 * implemented); the UCORR rows are never classified as raw observations.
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
proc discrim data=uc; class x; run;

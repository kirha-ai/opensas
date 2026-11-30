/* expect-rc: 2
 * STAT-DATASET-006: PROC DISCRIM reads calibration rows from a TYPE=QUAD data set with
 * _TYPE_ (S154 Appendix A, PDF p. 10891; Chapter 42 Input Data Sets). Reading
 * it is a STAT-DISCRIM-006 gap (D-009), never a raw-data analysis.
 * Invented data.
 */
data q(type=quad); length g $1 _type_ _name_ $8; g='A'; _type_='QUAD'; _name_='x'; x=-1; y=0.5; output; run;
proc discrim data=q; class g; var x y; run;

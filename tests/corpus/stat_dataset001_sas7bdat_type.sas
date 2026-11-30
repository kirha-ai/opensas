/* STAT-DATASET-001 (d): the data set TYPE= attribute is read from the
 * .sas7bdat file itself (ROW_SIZE subheader text ref), not only from the
 * opensas .labels sidecar. The three members in includes/dstype were written
 * by SAS 9.4 from invented data (no sidecar): corrin TYPE=CORR (5 rows,
 * label 'Invented corr'), covin TYPE=COV (300 rows over several pages),
 * plainin no TYPE=. SET does not copy TYPE= (SAS 9.4 rule).
 */
libname r "tests/corpus/includes/dstype";
data w; set r.corrin; run;
data _null_;
  length m $24 ty $8;
  do m = 'r.corrin', 'r.covin', 'r.plainin', 'w', 'r.plainin(type=cov)';
    id = open(m);
    ty = attrc(id, 'TYPE');
    n = attrn(id, 'NOBS');
    put m= ty= n=;
    rc = close(id);
  end;
run;
data _null_;
  set r.corrin;
  put _type_= _name_= x= y=;
run;

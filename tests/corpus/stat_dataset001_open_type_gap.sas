/* expect-rc: 2
 * STAT-DATASET-001 (g): OPEN() honours a lone TYPE= data set option; TYPE=
 * beside other data set options (valid SAS: OPEN accepts data set options)
 * is a loud gap, never a silent dsid 0 that drops the TYPE= override.
 * Invented data.
 */
data c; x=1; y=2; run;
data _null_;
  id = open('c(type=cov keep=x)');
  put id=;
run;

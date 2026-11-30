/* expect-rc: 2
 * STAT-DATASET-001 (d): a TYPE=COV member written by SAS 9.4 (invented data,
 * no _TYPE_ variable, no opensas sidecar) keeps its type when read from the
 * .sas7bdat file, so a special-input consumer sees it and fails visibly
 * (D-009 gap) instead of analysing the typed member as raw observations.
 */
libname r "tests/corpus/includes/dstype";
proc factor data=r.covin; var x; run;

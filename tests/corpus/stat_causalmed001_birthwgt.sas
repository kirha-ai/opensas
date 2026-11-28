/* expect-rc: 2
 * STAT-CAUSALMED-001: the chapter's Getting Started request on the public
 * SASHELP.BIRTHWGT sample data (shipped from SAS 9.4, see src/sashelp_tsv.zig).
 * Parsing, roles and the observation selection (100000 read, 93292 used, as
 * in the SAS reference listing; pinned in src/stat/causalmed_tests.zig) are
 * implemented; the fits and effects are STAT-CAUSALMED-002/-003/-004/-007, so
 * the step fails visibly (D-009 gap) and prints no numbers.
 */
options nodate nonumber nocenter;
title; footnote;
proc causalmed data=sashelp.birthwgt decomp;
class LowBirthWgt Smoking Death AgeGroup Married Race
Drinking SomeCollege /descending;
mediator LowBirthWgt = Smoking;
model Death = LowBirthWgt | Smoking;
covar AgeGroup Married Race Drinking SomeCollege;
evaluate 'Low Birth-Weight' LowBirthWgt='Yes' / nodecomp;
evaluate 'Normal Birth-Weight' LowBirthWgt='No' / nodecomp;
run;

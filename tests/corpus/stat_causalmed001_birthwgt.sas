/* STAT-CAUSALMED-001: the chapter's Getting Started request on the public
 * SASHELP.BIRTHWGT sample data (shipped from SAS 9.4, see src/sashelp_tsv.zig).
 * Expected listing: the SAS 9.4 reference listing of the ticket's
 * documented_feature original (same statements and options).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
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

/* STAT-GLM-021 (S154 pp.4161-4163, Computational Resources): requests the
 * section names take effect and leave results equivalent.
 * - SS4 (p.4163): requests only the Type IV table instead of Type III; with
 *   no missing cells (this unbalanced 2x2 has all four) Type IV equals the
 *   Type III values of the SAS reference listing (A 67.6, B 10.0, A*B 0.4);
 *   the SS4-only listing was confirmed by a SAS 9.4 run.
 * - THREADS / CPUCOUNT= / NOTHREADS system options (pp.4162-4163): parallel
 *   execution only changes speed; opensas always runs single-threaded (the
 *   mode SAS itself falls back to), so listings are identical.
 * - MULTIPASS: no utility file is used; listing identical.
 * Expected values from the SAS 9.4 Getting Started reference listing.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title 'Analysis of Unbalanced 2-by-2 Factorial';
data exp;
input A $ B $ Y @@;
datalines;
A1 B1 12 A1 B1 14 A1 B2 11 A1 B2 9
A2 B1 20 A2 B1 18 A2 B2 17
;
proc glm data=exp;
class A B;
model Y=A B A*B / ss4;
run;
options threads cpucount=4;
proc glm data=exp multipass;
class A B;
model Y=A B A*B / ss3;
run;
options nothreads;
proc glm data=exp;
class A B;
model Y=A B A*B / ss3;
run;

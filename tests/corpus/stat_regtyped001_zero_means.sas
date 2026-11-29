/* STAT-REGTYPED-001: a TYPE=CORR set without MEAN (means 0) and N = 2k
 * whose expansion cannot give an exactly zero anchored mean in any pair
 * rotation; fitted from the moments (src/stat/reg_moment.zig). Expected
 * values are independent arithmetic (b = Sxx^-1 Sxy with S = R*sd*sd'*(N-1),
 * F(2,3) tail (1+2F/3)^-1.5, t(3) closed form) in the listing layout SAS 9.4
 * prints for a set without MEAN (STAT-REG-001 close-out runs: Dependent Mean
 * 0, Intercept 0, t 0.00, p 1.0000, Coeff Var .). Invented data.
 */
ods graphics off;
data z(type=corr); input _type_ $ _name_ $ x1 x2 y;
datalines;
STD . 1.3 1.9 2.3
N . 6 6 6
CORR x1 1 0.2 0.17
CORR x2 0.2 1 0.3
CORR y 0.17 0.3 1
;
run;
proc reg data=z; model y = x1 x2; run; quit;

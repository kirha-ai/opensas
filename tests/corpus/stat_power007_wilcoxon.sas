/* STAT-POWER-007: TWOSAMPLEWILCOXON TEST=WMW, O'Brien-Castelloe
   approximation with ORDINAL distributions (S154 physical pp.7842-7847,
   formulas pp.7915-7917): forward power with NTOTAL=, N per group solve,
   SIDES=1/ALPHA= with pooled distinct value sets and an N total solve, and
   GROUPWEIGHTS=(1 2). Every listing below is the SAS 9.4 listing of the same
   statements (batched run of 2026-11-29, titles removed). */
proc power;
twosamplewilcoxon
vardist("A") = ordinal((1 2 3 4) : (0.1 0.3 0.4 0.2))
vardist("B") = ordinal((1 2 3 4) : (0.25 0.35 0.3 0.1))
variables = "A" | "B"
ntotal = 100 power = .;
run;
proc power;
twosamplewilcoxon
vardist("A") = ordinal((1 2 3 4) : (0.1 0.3 0.4 0.2))
vardist("B") = ordinal((1 2 3 4) : (0.25 0.35 0.3 0.1))
variables = "A" | "B"
power = 0.9 npergroup = .;
run;
proc power;
twosamplewilcoxon
vardist("A") = ordinal((1 2 3) : (0.2 0.5 0.3))
vardist("B") = ordinal((0 2 5) : (0.3 0.3 0.4))
variables = "A" | "B"
sides = 1 alpha = 0.025
power = 0.8 ntotal = .;
run;
proc power;
twosamplewilcoxon
vardist("A") = ordinal((1 2 3 4) : (0.1 0.3 0.4 0.2))
vardist("B") = ordinal((1 2 3 4) : (0.25 0.35 0.3 0.1))
variables = "A" | "B"
groupweights = (1 2)
ntotal = 90 power = .;
run;

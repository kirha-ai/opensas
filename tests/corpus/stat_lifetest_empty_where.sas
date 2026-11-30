/* STAT-LIFETEST-001: a WHERE statement that selects no observation: SAS
 * writes "NOTE: No observations were selected from data set WORK.E." and
 * "NOTE: The SAS System stopped processing this step because of errors.",
 * prints no listing and the job ends with exit status 0 (batched reference
 * run, 2026-11-28). Invented data.
 */
data e;
input time status g $;
datalines;
1 1 A
2 0 B
;
run;
proc lifetest data=e;
where time > 100;
time time*status(0);
strata g;
run;

/* expect-rc: 1
 * STAT-LIFETEST-001: a variable listed twice in STRATA is a user error (SAS:
 * "ERROR: Name is not unique!", step stopped, no listing).
 * Invented data.
 */
data r;
input time status sex $;
datalines;
1 1 F
2 0 M
3 1 F
4 1 M
;
run;
proc lifetest data=r notable;
time time*status(0);
strata sex sex;
run;

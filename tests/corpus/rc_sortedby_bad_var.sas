/* GAP-sortedbyopt: a SORTEDBY= name that is not a variable of the data set as
   written — unknown, removed by DROP=, or the old name of a RENAME= — is the
   SAS 9.4M9 ERROR pair "Variable g not found." / "Invalid value for the
   SORTEDBY option." expect-rc: 1 */
data a; g='a'; x=1; run;
data r(sortedby=g rename=(g=g2)); set a; run;

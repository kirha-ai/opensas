/* STAT-LOESS-001: BY groups; each group is fitted separately and every
 * table page carries the BY line (reference statement_by layout). Group 2
 * drops two observations by WHERE-free missing values, so its counts
 * differ. Melanoma data (S154 p. 5757); values from batched SAS 9.4 runs.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
ods graphics off;
data Melanoma;
input Year Incidences @@;
datalines;
1936 0.9 1937 0.8 1938 0.8 1939 1.3
1940 1.4 1941 1.2 1942 1.7 1943 1.8
1944 1.6 1945 1.5 1946 1.5 1947 2.0
1948 2.5 1949 2.7 1950 2.9 1951 2.5
1952 3.1 1953 2.4 1954 2.2 1955 2.9
1956 2.5 1957 2.6 1958 3.2 1959 3.8
1960 4.2 1961 3.9 1962 3.7 1963 3.3
1964 3.7 1965 3.9 1966 4.1 1967 3.8
1968 4.7 1969 4.4 1970 4.8 1971 4.8
1972 4.8
;
run;
data two;
  set Melanoma;
  g = 1; output;
  g = 2;
  if Year = 1938 then Incidences = .;
  if Year = 1940 then Year = .;
  output;
run;
proc sort data=two; by g; run;
proc loess data=two;
  by g;
  model Incidences=Year / smooth=0.4;
run;

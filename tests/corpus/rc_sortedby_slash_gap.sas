/* GAP-sortedbymore: `sortedby=by-clause / word` takes NODUPKEY, NODUPREC and
   ASCII (SAS 9.4M9 lists the word under "Collating Sequence"); any other
   collating sequence name was not measured on SAS and stops loudly instead
   of recording a plain sort order.
   expect-rc: 2 */
data a; g='a'; x=1; run;
data d(sortedby=g / ebcdic); set a; run;

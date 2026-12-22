/* GAP-sortedbyopt: `sortedby=by-clause / NODUPKEY` (and a collating sequence
   name) is documented and not built — it stops loudly instead of recording a
   plain sort order. (SAS 9.4M9 lists the word under "Collating Sequence".)
   expect-rc: 1 */
data a; g='a'; x=1; run;
data d(sortedby=g / nodupkey); set a; run;

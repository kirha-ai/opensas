/* Dw.p keeps the decimal point aligned across values of similar magnitude. The
   manual (Formats and Informats: Reference, Dw.p) gives only six D10.4 rows;
   the grouping below is real SAS 9.4 M9 output. D12.3 is the format ODS output
   data sets attach to nValue columns, D10. and D8. appear on CORR and FREQ
   tables. */
data _null_;
  do v = 0.0000123456789, 0.000123456789, 0.0123456789, 0.44110063, 1.766875, 16,
         99.8600648, 204, 999.5, 1234.5, 12345.678, 123456.789, 12345678.9,
         123456789012, 1e12, -16, -0.44110063, -1234.5, 0;
    put v d12.3 '|' v d10.4 '|' v d8.3 '|' v d12.5 '|' v d10. '|' v d16.3 '|' v d12.1 '|' v d8. '|';
  end;
  year = 1949; put year d4.0;
run;

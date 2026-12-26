# Public references for encrypted datasets

Public SAS documentation guided the implementation of `ENCRYPT=` and
`ENCRYPTKEY=`. The published SAS7BDAT format specification and open-source
readers and writers provided background on the file structure and metadata.

These references leave some details of the encrypted layout unspecified.
We created ten small datasets to check assumptions about the format during
development. The [repository tests](sas7bdat-aes-testing.md) generate their
own examples.

## References

- [SAS documentation on encryption providers](https://support.sas.com/documentation/cdl/en/secref/69831/HTML/default/n0gzdro5ac3enzn18qbmaqy4liz3.htm)
- [SAS data set option ENCRYPTKEY=](https://support.sas.com/documentation/cdl/en/ledsoptsref/69751/HTML/default/n0yzx049gh8pn3n1v7yrzagard3a.htm)
- [SAS documentation on data file encryption](https://documentation.sas.com/)
- [FredHutch SAS7BDAT format specification](https://github.com/FredHutch/sas7bdat-specification)
- [ReadStat](https://github.com/WizardMac/ReadStat), [parso](https://github.com/epam/parso), and the [R sas7bdat package](https://github.com/natecook1000/sas7bdat)

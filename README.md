# DLSKit Core

Swift libraries and a command-line tool for reproducible analysis of dynamic light scattering and zeta potential data. Read Malvern Zetasizer DTS, ZMES and text exports, inspect stored results, and export derived records without changing the original instrument files. This is analysis software, not instrument control or independent validation of a measurement.

This repository contains the core and CLI, not the SwiftUI app or its signing and release infrastructure. App downloads are maintained in [DLSKit Releases](https://github.com/ildunari/DLSKit-releases).

## Try it

Use Swift 6.2 or later. From the repository root:

```sh
swift run --package-path DLSCLI dlskit info examples/synthetic-size.csv -f table
swift test --package-path DLSCore
swift test --package-path DLSCLI
```

The synthetic example prints one size result at 105 nm with a PdI of 0.120. It is a format and workflow example, not experimental data.

The author’s code is MIT-licensed. Third-party notices, including OpenReadout and Swift Argument Parser, are in [licenses](licenses/).

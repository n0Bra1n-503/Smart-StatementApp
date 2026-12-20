# Smart Statement

An offline Flutter register for iPhone. Import Saraswat and IndusInd statement PDFs, review their transactions together by date, and filter or print the current view.

## Build on a Mac

Requires macOS with Xcode and Flutter stable 3.41 or later. Run these from the project folder.

```bash
bash setup-ios.sh
flutter analyze
flutter devices
flutter run -d <device-id>
```

The setup script generates the Flutter iOS runner and installs the native bridge from `native/AppDelegate.swift`. Run setup again after editing the bridge. To use a physical iPhone, open `ios/Runner.xcworkspace` in Xcode, choose a signing team for Runner, and use a unique bundle identifier. Enable Developer Mode on the phone when prompted.

## Import and review

1. Launch the app once. In Files, go to **On My iPhone → Smart Statement** and copy the two local PDFs into that folder.
2. In the app, choose **Add Saraswat** or **Add IndusInd** and select the corresponding file. You can add more than one statement per bank.
3. The register groups results by transaction date, newest first. The import cards show each statement's declared date range when available, otherwise the dates covered by the extracted transactions.
4. Search for a party or use **Filters** to select an exact party, bank, date range, amount range, or credit/debit. Tap a transaction to zoom into its original PDF row.
5. **Print** uses the current filtered or unfiltered view. Confirming and selecting a printer sends the report to that printer.

The supplied Saraswat and IndusInd samples contain 19 and 17 transaction rows respectively. For a device smoke test, import both and check for 36 combined rows. Search for TANNU ENTERPRISES and BHALLA CATERING SERVICES, open each result's source crop, and try several filters before printing.

## Local data

The app uses Apple's PDFKit and stores PDFs and extracted rows in its private Application Support directory. The vault and the app's local Files folder are excluded from backups. Import and review do not require internet access, and there are no runtime network dependencies. For an offline check, use airplane mode after installing the app and before copying local PDFs.

The same PDF cannot be imported twice. Different exports with overlapping transactions can show repeated entries. Remove a statement from the register using the trash button. Remove the separate import copy from Files when you no longer need it there.

This first version supports selectable-text PDFs in the supplied layouts. Wrapped names are reconstructed from the PDF, and name fragments cut off by the bank may be incomplete. Image-only scans, password-protected files, and different layouts are unsupported. Review extracted rows against the source before using the register for reconciliation.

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

## First launch and settings

The welcome screens explain PDF extraction and OCR limitations. Choose one or both supported banks to open the register. Use **Settings** to change the selection later. Disabled banks are hidden from the register and import controls. Their saved statements stay on the device.

## Import and review

1. In the app, tap **Add Saraswat** or **Add IndusInd** to open the iOS Files picker.
2. Under **Browse → On My iPhone**, select the PDF from its existing folder. You can add more than one statement per bank.
3. The register groups results by transaction date, newest first. The import cards show each statement's declared date range when available, otherwise the dates covered by the extracted transactions.
4. Search for a party or use **Filters** to select an exact party, bank, date range, amount range, or credit/debit. Tap a transaction to zoom into its original PDF row.
5. **Print** uses the current filtered or unfiltered view. Confirming and selecting a printer sends the report to that printer.

The supplied Saraswat and IndusInd samples contain 19 and 17 transaction rows respectively. For a device smoke test, import both and check for 36 combined rows. Search for TANNU ENTERPRISES and BHALLA CATERING SERVICES, open each result's source crop, and try several filters before printing.

## Local data

The app uses Apple's PDFKit and stores PDFs and extracted rows in its private Application Support directory. The vault and the app's own Files folder are excluded from backups. When importing, the app reads the selected local PDF and leaves the source file in place. Choose a PDF under **On My iPhone** to avoid using a cloud location. Import and review do not require internet access, and there are no runtime network dependencies. For an offline check, use airplane mode after installing the app and before selecting local PDFs.

The same PDF cannot be imported twice. Different exports with overlapping transactions can show repeated entries. Remove a statement from the register using the trash button. The original PDF remains in its existing Files folder.

The parser is based on the supplied layouts and tries on-device Apple Vision text recognition when a page yields no transaction rows from the PDF text layer. Import cards flag unreadable rows or pages and identify when amounts need review after scanning. Other layouts, rotated pages, and password-protected PDFs may require a fresh export from the bank. Review extracted rows against the source before reconciliation.

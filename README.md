# Smart Statement

An offline Flutter register for iPhone. Import Saraswat, IndusInd, Axis Bank, State Bank of India, Bank of Baroda, Canara Bank, ICICI Bank, HDFC Bank, and RBL Bank statement PDFs, review their transactions together by date, and filter or print the current view.

Locked PDFs can be imported: the app asks for the password, does not save it, and keeps an unlocked copy of the PDF in its private storage.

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

The welcome screens explain PDF extraction and OCR limitations. Choose one or more supported banks to open the register. Use **Settings** to change the selection later. Disabled banks are hidden from the register and import controls. Their saved statements stay on the device.

## Import and review

1. In the app, tap **Add Saraswat**, **Add IndusInd**, **Add Axis Bank**, **Add SBI**, **Add Bank of Baroda**, **Add Canara**, **Add ICICI**, **Add HDFC**, or **Add RBL** (search for banks and turn them on in Settings) to open the iOS Files picker.
2. Select the PDF from **Recents** or any available location under **Browse** in Files. You can add more than one statement per bank.
3. The register groups results by transaction date, newest first. The import cards show each statement's declared date range when available, otherwise the dates covered by the extracted transactions.
4. Search for a party or use **Filters** to select an exact party, bank, date range, amount range, or credit/debit. Tap a transaction to zoom into its original PDF row.
5. **Print** uses the current filtered or unfiltered view. Confirming and selecting a printer sends the report to that printer.

The supplied Saraswat and IndusInd samples contain 19 and 17 transaction rows respectively. For a device smoke test, import both and check for 36 combined rows. Search for TANNU ENTERPRISES and BHALLA CATERING SERVICES, open each result's source crop, and try several filters before printing. The supplied Axis export contains 44 dated transaction rows, followed by reference material. In Axis, search for PAYTM PAYMENTS SERVICES LIM.

SBI, Bank of Baroda, Canara, ICICI, HDFC, and RBL statements are read from the PDF text layer. Scanned pages from these banks are flagged for review; their transactions are not read with text recognition.

## Local data

The app uses Apple's PDFKit and stores PDFs and extracted rows in its private Application Support directory. The vault and the app's own Files folder are excluded from backups. The Files picker provides a copy for import and leaves the original PDF in place. A cloud provider may need an internet connection to make its file available. Smart Statement processes the copy on-device, and importing locally stored PDFs and reviewing saved statements work offline. For an offline check, use airplane mode after installing the app and before selecting local PDFs.

The same PDF cannot be imported twice. Different exports with overlapping transactions can show repeated entries. Remove a statement from the register using the trash button. The original PDF remains in its existing Files folder.

The parser is based on the supplied layouts and tries on-device Apple Vision text recognition when a page yields no transaction rows from the PDF text layer. Use **Review unreadable entries** on the import card to open each located row crop. If the parser cannot locate individual rows on a page, review the whole page. Older imports with unreadable counts can be rescanned from their saved PDFs. Rows awaiting review stay outside the register and its totals. Other layouts, rotated pages, and password-protected PDFs may require a fresh export from the bank. Review extracted rows against the source before reconciliation.

## Export diagnostics

Open **Statements → Review unreadable entries → Export diagnostics ZIP**. Choose **Report only** for a masked JSON report, or **Include row images** for the report and crops of flagged transactions. Whole pages and the original PDF are excluded. For an import that fails before creating a statement, tap **Export error** in the error notification.

Find the ZIP in **Files → On My iPhone → Smart Statement → Diagnostics**. Review any included images before sharing. They can contain transaction details.

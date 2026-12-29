# Pharmacy Store Application

The project has two application folders: `backend` (FastAPI) and `frontend` (Flutter). The backend uses PostgreSQL as its primary database.

## Product principles
- Mobile-first, practical for small/rural medical shops; support Telugu and English in the product UI.
- The Inventory, Batches & Stock Ledger is the source of truth for stock. All stock changes must be recorded through controlled ledger movements.
- Purchase-invoice OCR and end-of-day sales-report OCR create **drafts**. Stock changes only after a user reviews and confirms the document.
- Duplicate report submissions/retries must not apply the same movement twice.
- Do not put Postgres credentials in frontend/mobile code. Only the backend connects to the database.
- Never silently delete posted stock movements; use a reversal or adjustment with an audit trail.

## Repository layout
```text
backend/        FastAPI API scaffold, shared configuration, module packages and tests
frontend/       Flutter pharmacy management app across all 12 modules
.github/        Pull request and issue templates
```

## Requirements

- Python 3.11 or later
- PostgreSQL 13 or later
- Flutter/Dart versions allowed by `frontend/pubspec.yaml`
- Chrome, Windows desktop, or an Android emulator/device
- Tesseract OCR installed on the backend host for bill-image OCR

## Configure PostgreSQL

1. Start the local PostgreSQL service. If it is already listening on port 5432, do not start a second server.
2. Create `pharmacy_store_dev` (or `medishop_dev`) only if it does not already exist. Do not drop or recreate a database that contains application data.
3. Copy `backend/.env.example` to `backend/.env` if a local env file does not already exist. Set `DATABASE_URL` to the connection string for the intended database and set a unique `JWT_ACCESS_SECRET` of at least 32 bytes. Keep the env file and database credentials out of source control and out of the Flutter app.
4. In PowerShell, initialize the schema and seed missing demo accounts:

   ```powershell
   Set-Location backend
   .\.venv\Scripts\Activate.ps1
   python -m scripts.init_db
   python -m scripts.seed_demo
   ```

   If `backend/.venv` does not exist, create it with `python -m venv .venv`, then install `python -m pip install -r requirements.txt`.

## Load the shared starting data (seed)

Git holds code, not database rows. To start with the same data as the rest of the team (medicine catalogue, demo shop, stock, customers, bills, purchase invoices, special orders), run these once on a **new, empty** database instead of `seed_demo`:

```powershell
Set-Location backend
python -m scripts.init_db          # create the tables
python -m scripts.seed_catalog     # 256k-item medicine catalogue from data/master_catalog.csv
python -m scripts.seed_snapshot    # shop data from seed_data/snapshot/
```

- Seeded users sign in with the `SEED_OWNER_PASSWORD` from your `backend/.env`. The Super Admin uses `SEED_SUPERADMIN_PASSWORD` (or the owner password if that is empty).
- Running `seed_snapshot` again is safe: rows that already exist are skipped. Everything loads in one transaction, so a failure writes nothing.
- After loading, your database is your own. What you change in the app stays on your machine.
- To start over, drop and recreate the database and run the three commands again.

To share your current data as the new starting point, export it and commit the files:

```powershell
python -m scripts.export_seed_snapshot   # rewrites seed_data/snapshot/*.csv
```

The export leaves out the medicine catalogue (it has its own seed), sign-in sessions, idempotency keys, sent-email logs, and password hashes. Use test data only: the files contain whatever was typed into the app, such as customer names and phone numbers.

## Run the application

Start the API in one PowerShell window:

```powershell
Set-Location backend
uvicorn app.main:app --reload --host 127.0.0.1 --port 8000
```

Verify `http://127.0.0.1:8000/health` and `http://127.0.0.1:8000/ready`.

Start Flutter in another PowerShell window:

```powershell
Set-Location frontend
flutter pub get
flutter run -d web-server --web-hostname 127.0.0.1 --web-port 5200 --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

Open `http://127.0.0.1:5200`. FastAPI endpoints use the `/api` and `/api/v1` prefixes; interactive API docs are at `http://127.0.0.1:8000/docs`.

## Verify changes

```powershell
Set-Location backend
python -m pytest -q
python -m compileall -q app scripts tests
```

```powershell
Set-Location frontend
flutter analyze
flutter test
flutter build web --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

## Data and operational notes

- Inventory quantities are recorded in `stock_movements`; stock adjustments are transactional. Review supplier invoice/OCR suggestions before adding stock.
- Bill-image OCR requires both the Python packages and the Tesseract executable. OCR only suggests bill lines; it does not alter inventory.
- Email delivery requires SMTP configuration. Without SMTP, recorded notifications remain available in the app.
- The API remains available for liveness when PostgreSQL is unavailable, but `/ready` and database-backed operations return an explicit error; they never use a fallback database.
- Never commit env files, tokens, database dumps, patient/customer data, or real invoices.

# Outward Sales Report Scanning & Stock Deduction (Frontend Module)

**Location:** `frontend/lib/modules/outward_sales_report_scanning/`

## Architecture & Directory Structure
- **`models/`**: Domain models including `SalesReport`, `SalesLineItem`, `MatchConfidence`, `SalesReportStatus`, and unit conversions.
- **`screens/`**:
  - `sales_hub_screen.dart` — Sales report history and status dashboard.
  - `sales_report_scan_screen.dart` — 5-step camera capture, OCR review, match resolver, and confirmation wizard.
  - `sales_report_detail_screen.dart` — Full audit and deduction detail view.
- **`widgets/`**:
  - `sales_line_card.dart` — Line review and correction card.
  - `sales_stock_deduction_summary_card.dart` — Proposed stock deduction preview card.
- **`services/`**:
  - `mock_sales_ocr_adapter.dart` — OCR simulation and local state management.
  - `sales_report_api_service.dart` — HTTP client service calling backend endpoints.
- **`providers/`**:
  - `sales_report_provider.dart` — Reactive `ChangeNotifier` state management for reports and line edits.
- **`outward_sales_report_scanning.dart`**: Unified module export barrel file.

## Test Coverage
Located under `frontend/test/outward_sales_report_scanning/`:
- `sales_report_model_test.dart` — Model conversions, loose-unit math, and status logic.
- `sales_report_provider_test.dart` — Reactive state management tests.
- `sales_report_widgets_test.dart` — UI component rendering tests.


import '../../../api/api_client.dart';
import '../../../api/models.dart';

/// One switch point for the backend catalogue and the development fallback.
class MedicineCatalogueAdapter {
  const MedicineCatalogueAdapter();

  static const demoMedicines = <MedicineOption>[
    MedicineOption(id: 'm-telma', name: 'Telma 40', unit: 'strip'),
    MedicineOption(id: 'm-metformin', name: 'Metformin 500', unit: 'strip'),
    MedicineOption(id: 'm-glycomet', name: 'Glycomet GP 2', unit: 'strip'),
    MedicineOption(id: 'm-amlodipine', name: 'Amlodipine 5', unit: 'strip'),
    MedicineOption(id: 'm-thyronorm', name: 'Thyronorm 50', unit: 'strip'),
    MedicineOption(id: 'm-ecosprin', name: 'Ecosprin 75', unit: 'strip'),
    MedicineOption(id: 'm-atorva', name: 'Atorva 10', unit: 'strip'),
    MedicineOption(id: 'm-rosuvas', name: 'Rosuvas 10', unit: 'strip'),
    MedicineOption(id: 'm-dolo', name: 'Dolo 650', unit: 'strip'),
    MedicineOption(id: 'm-pantop', name: 'Pantop 40', unit: 'strip'),
  ];

  Future<List<MedicineOption>> load(ApiClient api, String storeId) async {
    try {
      final medicines = await api.listMedicines(storeId);
      if (medicines.isNotEmpty) return medicines;
    } catch (_) {
      // Keep refill entry available when the catalogue service is unavailable.
    }
    return demoMedicines;
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/constants/app_constants.dart';
import '../../../../core/providers/database_providers.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/currency_formatter.dart';
import '../../../categories/data/category_repository_impl.dart';
import '../../../categories/domain/category.dart';
import '../../domain/record.dart';

class _CustomFieldEntryInput {
  final TextEditingController keyController;
  final TextEditingController valueController;

  _CustomFieldEntryInput({String key = '', String value = ''})
      : keyController = TextEditingController(text: key),
        valueController = TextEditingController(text: value);

  void dispose() {
    keyController.dispose();
    valueController.dispose();
  }
}

class AddAssetSheet extends ConsumerStatefulWidget {
  final String? initialCategoryId;

  const AddAssetSheet({super.key, this.initialCategoryId});

  @override
  ConsumerState<AddAssetSheet> createState() => _AddAssetSheetState();
}

class _AddAssetSheetState extends ConsumerState<AddAssetSheet> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _brandController = TextEditingController();
  final _modelController = TextEditingController();
  final _serialController = TextEditingController();
  final _locationController = TextEditingController();
  final _deedNumberController = TextEditingController();
  final _licensePlateController = TextEditingController();
  final _odometerController = TextEditingController();
  final _pmsDistanceController = TextEditingController(text: '5000');
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();

  // Family member template controllers & state
  final _familyPhoneController = TextEditingController();
  final _familyIdNumberController = TextEditingController();
  final _familyMedicalNotesController = TextEditingController();
  String _familyRelationship = 'Spouse';
  DateTime? _familyBirthdate;
  String _familyBloodType = 'Unknown';

  int _pmsMonths = 6;
  String? _selectedCategoryId;
  String _condition = 'Good';
  String _selectedCurrency = AppConstants.defaultCurrency;
  DateTime? _purchaseDate;
  DateTime? _warrantyExpiryDate;
  final List<_CustomFieldEntryInput> _customFields = [];
  bool _isWarrantyAndNotesExpanded = false;
  bool _isCustomFieldsExpanded = false;
  bool _isSubmitting = false;

  static const List<String> _currencies = [
    'PHP',
    'USD',
    'EUR',
    'GBP',
    'JPY',
    'CAD',
    'AUD',
    'SGD',
  ];

  static const List<String> _familyRelationships = [
    'Spouse',
    'Child',
    'Parent',
    'Sibling',
    'Pet',
    'Other',
  ];

  static const List<String> _bloodTypes = [
    'A+',
    'A-',
    'B+',
    'B-',
    'AB+',
    'AB-',
    'O+',
    'O-',
    'Unknown',
  ];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCategoryId;
    _selectedCategoryId =
        initial == CategoryRepositoryImpl.billsExpensesCategoryId ? null : initial;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _brandController.dispose();
    _modelController.dispose();
    _serialController.dispose();
    _locationController.dispose();
    _deedNumberController.dispose();
    _licensePlateController.dispose();
    _odometerController.dispose();
    _pmsDistanceController.dispose();
    _amountController.dispose();
    _descriptionController.dispose();
    _familyPhoneController.dispose();
    _familyIdNumberController.dispose();
    _familyMedicalNotesController.dispose();
    for (final cf in _customFields) {
      cf.dispose();
    }
    super.dispose();
  }

  Future<void> _pickFamilyBirthdate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _familyBirthdate ?? DateTime(now.year - 25, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _familyBirthdate = picked);
    }
  }

  DateTime _addCalendarMonths(DateTime from, int months) {
    final targetYear = from.year + (from.month + months - 1) ~/ 12;
    final targetMonth = (from.month + months - 1) % 12 + 1;
    final maxDays = DateTime(targetYear, targetMonth + 1, 0).day;
    final targetDay = from.day > maxDays ? maxDays : from.day;
    return DateTime(targetYear, targetMonth, targetDay, from.hour, from.minute, from.second);
  }

  String _formatDate(DateTime date) {
    final monthStr = date.month.toString().padLeft(2, '0');
    final dayStr = date.day.toString().padLeft(2, '0');
    return '${date.year}-$monthStr-$dayStr';
  }

  Future<void> _pickPurchaseDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _purchaseDate ?? now,
      firstDate: DateTime(1900),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() => _purchaseDate = picked);
    }
  }

  Future<void> _pickWarrantyExpiryDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _warrantyExpiryDate ?? now.add(const Duration(days: 365)),
      firstDate: DateTime(1990),
      lastDate: now.add(const Duration(days: 365 * 30)),
    );
    if (picked != null) {
      setState(() => _warrantyExpiryDate = picked);
    }
  }

  Future<void> _openAddCategoryDialog(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final nameController = TextEditingController();
    final dialogKey = GlobalKey<FormState>();

    try {
      final createdName = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Theme.of(ctx).dialogTheme.backgroundColor ?? Theme.of(ctx).cardColor,
          title: const Text('Add New Category', style: AppTypography.cardTitle),
          content: Form(
            key: dialogKey,
            child: TextFormField(
              controller: nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Category Name *',
                hintText: 'e.g. Art & Antiques',
              ),
              validator: (val) {
                if (val == null || val.trim().isEmpty) {
                  return 'Category name is required';
                }
                return null;
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (dialogKey.currentState!.validate()) {
                  Navigator.of(ctx).pop(nameController.text.trim());
                }
              },
              child: const Text('Create'),
            ),
          ],
        ),
      );

      if (createdName != null && createdName.isNotEmpty) {
        try {
          final now = DateTime.now().toUtc();
          final catId = 'cat-${const Uuid().v4()}';
          final newCategory = Category(
            id: catId,
            workspaceId: AppConstants.defaultWorkspaceId,
            name: createdName,
            iconKey: 'folder_outlined',
            colorHex: '#1E4B38',
            isSystem: false,
            createdAt: now,
          );

          final catRepo = ref.read(categoryRepositoryProvider);
          await catRepo.createCategory(newCategory);
          ref.invalidate(defaultCategoriesStreamProvider);

          if (mounted) {
            setState(() {
              _selectedCategoryId = catId;
            });
          }
        } catch (e) {
          messenger.showSnackBar(
            SnackBar(
              content: Text('Failed to create category: $e'),
              backgroundColor: AppColors.statusDangerStroke,
            ),
          );
        }
      }
    } finally {
      nameController.dispose();
    }
  }

  void _addCustomField() {
    setState(() {
      _customFields.add(_CustomFieldEntryInput());
    });
  }

  void _removeCustomField(int index) {
    setState(() {
      final item = _customFields.removeAt(index);
      item.dispose();
    });
  }

  Map<String, String> _buildCustomFieldMap({required String? categoryId}) {
    final customFieldMap = <String, String>{};
    if (categoryId == 'cat-family') {
      customFieldMap['Relationship'] = _familyRelationship;
      if (_familyBirthdate != null) {
        customFieldMap['Birthdate'] = _formatDate(_familyBirthdate!);
      }
      customFieldMap['Blood Type'] = _familyBloodType;
      if (_familyPhoneController.text.trim().isNotEmpty) {
        customFieldMap['Contact / Emergency Phone'] = _familyPhoneController.text.trim();
      }
      if (_familyIdNumberController.text.trim().isNotEmpty) {
        customFieldMap['ID / Insurance / PhilHealth No.'] = _familyIdNumberController.text.trim();
      }
      if (_familyMedicalNotesController.text.trim().isNotEmpty) {
        customFieldMap['Medical Notes & Allergies'] = _familyMedicalNotesController.text.trim();
      }
    } else {
      if (categoryId == 'cat-properties' && _deedNumberController.text.trim().isNotEmpty) {
        customFieldMap['Title / Deed Number'] = _deedNumberController.text.trim();
      }
      if (categoryId == 'cat-vehicles' && _licensePlateController.text.trim().isNotEmpty) {
        customFieldMap['License Plate'] = _licensePlateController.text.trim();
      }
    }
    for (final cf in _customFields) {
      final k = cf.keyController.text.trim();
      final v = cf.valueController.text.trim();
      if (k.isNotEmpty && v.isNotEmpty) {
        customFieldMap[k] = v;
      }
    }
    return customFieldMap;
  }

  Future<void> _submit(String? effectiveCategoryId) async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);

    try {
      final repo = ref.read(recordRepositoryProvider);
      final recordId = const Uuid().v4();
      final now = DateTime.now().toUtc();

      final isFamily = effectiveCategoryId == 'cat-family';
      final isVehicle = effectiveCategoryId == 'cat-vehicles';
      final int? amountMinor =
          isFamily ? null : CurrencyFormatter.parseMajorToMinor(_amountController.text);

      final parsedOdometer = isVehicle ? int.tryParse(_odometerController.text.trim()) : null;
      final parsedPmsDistance = isVehicle ? int.tryParse(_pmsDistanceController.text.trim()) : null;
      final initialTargetOdo = (isVehicle && parsedOdometer != null && parsedPmsDistance != null)
          ? parsedOdometer + parsedPmsDistance
          : null;
      final initialDueDate = isVehicle ? _addCalendarMonths(now, _pmsMonths) : null;
      final customFieldMap = _buildCustomFieldMap(categoryId: effectiveCategoryId);

      await repo.createAssetRecord(
        record: Record(
          id: recordId,
          workspaceId: AppConstants.defaultWorkspaceId,
          categoryId: effectiveCategoryId,
          recordType: 'asset',
          title: _titleController.text.trim(),
          description: isFamily
              ? (_familyMedicalNotesController.text.trim().isEmpty
                  ? null
                  : _familyMedicalNotesController.text.trim())
              : (_descriptionController.text.trim().isEmpty
                  ? null
                  : _descriptionController.text.trim()),
          createdAt: now,
          updatedAt: now,
        ),
        asset: Asset(
          recordId: recordId,
          brand: isFamily || _brandController.text.trim().isEmpty ? null : _brandController.text.trim(),
          model: isFamily || _modelController.text.trim().isEmpty ? null : _modelController.text.trim(),
          serialNumber: isFamily || _serialController.text.trim().isEmpty ? null : _serialController.text.trim(),
          condition: isFamily ? null : _condition,
          purchaseDate: isFamily ? null : _purchaseDate,
          purchaseAmountMinor: isFamily ? null : amountMinor,
          purchaseCurrency: isFamily ? AppConstants.defaultCurrency : _selectedCurrency,
          locationDescription: isFamily || _locationController.text.trim().isEmpty
              ? null
              : _locationController.text.trim(),
          warrantyExpiryDate: isFamily ? null : _warrantyExpiryDate,
          odometerReading: isVehicle ? parsedOdometer : null,
          pmsDistanceIntervalKm: isVehicle ? parsedPmsDistance : null,
          pmsTimeIntervalMonths: isVehicle ? _pmsMonths : null,
          nextPmsOdometerTarget: initialTargetOdo,
          nextPmsDueDate: initialDueDate,
        ),
        customFields: customFieldMap.isEmpty ? null : customFieldMap,
      );

      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to save record: $e'),
            backgroundColor: AppColors.statusDangerStroke,
          ),
        );
      }
    }
  }

  String? _resolveEffectiveCategoryId(AsyncValue<List<Category>> categoriesAsync) {
    final loaded = categoriesAsync.asData?.value;
    if (loaded == null) {
      return _selectedCategoryId == CategoryRepositoryImpl.billsExpensesCategoryId
          ? null
          : _selectedCategoryId;
    }
    final isActiveAssetCategory = loaded.any(
      (c) => c.id == _selectedCategoryId && c.id != CategoryRepositoryImpl.billsExpensesCategoryId,
    );
    return isActiveAssetCategory ? _selectedCategoryId : null;
  }

  String _headerTitleFor(String? categoryId) {
    switch (categoryId) {
      case 'cat-vehicles':
        return 'Add Vehicle';
      case 'cat-appliances':
        return 'Add Appliance';
      case 'cat-family':
        return 'Add Family Member';
      case 'cat-properties':
        return 'Add Property';
      default:
        return 'New Asset Record';
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(defaultCategoriesStreamProvider);
    final effectiveCategoryId = _resolveEffectiveCategoryId(categoriesAsync);
    final isFamily = effectiveCategoryId == 'cat-family';
    final theme = Theme.of(context);
    final sheetBg = theme.bottomSheetTheme.backgroundColor ?? theme.cardColor;

    return Container(
      decoration: BoxDecoration(
        color: sheetBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppTheme.sheetRadius)),
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 10,
          bottom: MediaQuery.of(context).viewInsets.bottom + 10,
        ),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _headerTitleFor(effectiveCategoryId),
                      style: AppTypography.sectionTitle.copyWith(color: context.textPrimary),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _titleController,
                  decoration: InputDecoration(
                    labelText: isFamily ? 'Full Name *' : 'Asset Title *',
                    hintText: isFamily ? 'e.g. Maria Santos' : 'e.g. Living Room Smart TV',
                  ),
                  autofocus: true,
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return isFamily ? 'Full name is required' : 'Title is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 8),
                // Category Selector & "+ Add New Category" action (excluding Bills & Expenses)
                categoriesAsync.when(
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                  data: (categories) {
                    final assetCategories = categories
                        .where((cat) => cat.id != CategoryRepositoryImpl.billsExpensesCategoryId)
                        .toList();
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: const Key('asset_category_dropdown'),
                            isExpanded: true,
                            initialValue: effectiveCategoryId,
                            decoration: const InputDecoration(labelText: 'Category'),
                            items: [
                              const DropdownMenuItem<String>(
                                value: null,
                                child: Text(
                                  'General / Uncategorized',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ...assetCategories.map(
                                (cat) => DropdownMenuItem<String>(
                                  value: cat.id,
                                  child: Text(cat.name, overflow: TextOverflow.ellipsis),
                                ),
                              ),
                            ],
                            onChanged: (val) => setState(() => _selectedCategoryId = val),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: 'Add New Category',
                          icon: Icon(Icons.add_circle_outline, color: context.brandAccent),
                          onPressed: () => _openAddCategoryDialog(context),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                // Category-Specific Template Fields (Preserving all controller values non-destructively)
                _buildTemplateFields(context, effectiveCategoryId),
                if (!isFamily) ...[
                  const SizedBox(height: 8),
                  // Common Acquisition & Financial Section
                  _buildAcquisitionSection(context),
                ],
                const SizedBox(height: 8),
                // User-Defined Custom Fields Section
                _buildCustomFieldsSection(context),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: _isSubmitting ? null : () => _submit(effectiveCategoryId),
                  child: _isSubmitting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text(isFamily ? 'Save Family Member' : 'Save Asset Record'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTemplateFields(BuildContext context, String? categoryId) {
    if (categoryId == 'cat-family') {
      return _buildFamilyTemplateFields(context);
    }
    if (categoryId == 'cat-vehicles') {
      return _buildVehicleTemplateFields(context);
    }
    if (categoryId == 'cat-properties') {
      return _buildPropertyTemplateFields(context);
    }
    if (categoryId == 'cat-appliances' || categoryId == 'cat-electronics') {
      return _buildApplianceTemplateFields(context);
    }
    if (categoryId == 'cat-furniture' || categoryId == 'cat-tools') {
      return _buildFurnitureTemplateFields(context);
    }

    // General / Default Template
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _brandController,
                decoration: const InputDecoration(labelText: 'Brand', hintText: 'e.g. Sony'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _modelController,
                decoration: const InputDecoration(labelText: 'Model', hintText: 'e.g. Bravia 65"'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _serialController,
                decoration: const InputDecoration(labelText: 'Serial No.', hintText: 'e.g. SN-49281'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildConditionDropdown(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextFormField(
          controller: _locationController,
          decoration: const InputDecoration(labelText: 'Location', hintText: 'e.g. Living Room / Garage'),
        ),
      ],
    );
  }

  Widget _buildVehicleTemplateFields(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.directions_car_outlined, size: 18, color: context.brandAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Vehicle PMS Limits & Odometer',
                  style: AppTypography.cardTitle.copyWith(fontSize: 14, color: context.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _brandController,
                  decoration: InputDecoration(
                    labelText: 'Brand / Make',
                    hintText: 'e.g. Toyota',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _modelController,
                  decoration: InputDecoration(
                    labelText: 'Model',
                    hintText: 'e.g. RAV4 Hybrid',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _serialController,
                  decoration: InputDecoration(
                    labelText: 'VIN / Serial',
                    hintText: 'e.g. 4T1B...',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _licensePlateController,
                  decoration: InputDecoration(
                    labelText: 'License Plate',
                    hintText: 'e.g. ABC-1234',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _odometerController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Current Odometer (km)',
              hintText: 'e.g. 15000',
              prefixIcon: const Icon(Icons.speed, size: 20),
              filled: true,
              fillColor: context.surfaceCard,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _pmsDistanceController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'PMS Distance (km)',
                    hintText: 'e.g. 5000',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: const Key('vehicle_pms_time_dropdown'),
                  isExpanded: true,
                  initialValue: _pmsMonths,
                  decoration: InputDecoration(
                    labelText: 'PMS Time Limit',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 3,
                      child: Text('3 months', overflow: TextOverflow.ellipsis),
                    ),
                    DropdownMenuItem(
                      value: 6,
                      child: Text('6 months', overflow: TextOverflow.ellipsis),
                    ),
                    DropdownMenuItem(
                      value: 12,
                      child: Text('12 months', overflow: TextOverflow.ellipsis),
                    ),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _pmsMonths = val);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _locationController,
                  decoration: InputDecoration(
                    labelText: 'Parking / Garage',
                    hintText: 'e.g. Main Garage Bay 1',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildConditionDropdown(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPropertyTemplateFields(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.home_work_outlined, size: 18, color: context.brandAccent),
              const SizedBox(width: 8),
              Text(
                'Property Details',
                style: AppTypography.cardTitle.copyWith(fontSize: 14, color: context.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _locationController,
            decoration: InputDecoration(
              labelText: 'Address / Location',
              hintText: 'e.g. 123 Heritage Way',
              filled: true,
              fillColor: context.surfaceCard,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _deedNumberController,
                  decoration: InputDecoration(
                    labelText: 'Title / Deed Number',
                    hintText: 'e.g. TCT-987654',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildConditionDropdown(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildApplianceTemplateFields(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.devices_outlined, size: 18, color: context.brandAccent),
              const SizedBox(width: 8),
              Text(
                'Appliance / Electronic Details',
                style: AppTypography.cardTitle.copyWith(fontSize: 14, color: context.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _brandController,
                  decoration: InputDecoration(
                    labelText: 'Brand',
                    hintText: 'e.g. Sony',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _modelController,
                  decoration: InputDecoration(
                    labelText: 'Model',
                    hintText: 'e.g. Bravia 65"',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _serialController,
                  decoration: InputDecoration(
                    labelText: 'Serial No.',
                    hintText: 'e.g. SN-49281',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildConditionDropdown(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _locationController,
            decoration: InputDecoration(
              labelText: 'Location / Room',
              hintText: 'e.g. Living Room / Kitchen',
              filled: true,
              fillColor: context.surfaceCard,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFurnitureTemplateFields(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.home_repair_service_outlined, size: 18, color: context.brandAccent),
              const SizedBox(width: 8),
              Text(
                'Furniture & Tools Details',
                style: AppTypography.cardTitle.copyWith(fontSize: 14, color: context.textPrimary),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _brandController,
                  decoration: InputDecoration(
                    labelText: 'Brand / Maker',
                    hintText: 'e.g. Herman Miller',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _modelController,
                  decoration: InputDecoration(
                    labelText: 'Model / Type',
                    hintText: 'e.g. Aeron Chair',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _locationController,
                  decoration: InputDecoration(
                    labelText: 'Location / Room',
                    hintText: 'e.g. Home Office / Workshop',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildConditionDropdown(),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: _serialController,
            decoration: InputDecoration(
              labelText: 'Serial / Part No. (optional)',
              hintText: 'e.g. SN-8821',
              filled: true,
              fillColor: context.surfaceCard,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFamilyTemplateFields(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.people_outlined, size: 18, color: context.brandAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Family Member Details',
                  style: AppTypography.cardTitle.copyWith(fontSize: 14, color: context.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('family_relationship_dropdown'),
                  isExpanded: true,
                  initialValue: _familyRelationship,
                  decoration: InputDecoration(
                    labelText: 'Relationship',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                  items: _familyRelationships
                      .map(
                        (rel) => DropdownMenuItem(
                          value: rel,
                          child: Text(rel, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _familyRelationship = val);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: const Key('family_blood_type_dropdown'),
                  isExpanded: true,
                  initialValue: _familyBloodType,
                  decoration: InputDecoration(
                    labelText: 'Blood Type',
                    filled: true,
                    fillColor: context.surfaceCard,
                  ),
                  items: _bloodTypes
                      .map(
                        (bt) => DropdownMenuItem(
                          value: bt,
                          child: Text(bt, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _familyBloodType = val);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          InkWell(
            key: const Key('family_birthdate_picker'),
            onTap: _pickFamilyBirthdate,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: context.surfaceCard,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: context.borderSubtle),
              ),
              child: Row(
                children: [
                  Icon(Icons.cake_outlined, size: 18, color: context.brandAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _familyBirthdate == null
                          ? 'Birthdate (optional)'
                          : 'Birthdate: ${_formatDate(_familyBirthdate!)}',
                      style: AppTypography.bodyPrimary.copyWith(
                        color: _familyBirthdate == null
                            ? context.textSecondary
                            : context.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_familyBirthdate != null)
                    GestureDetector(
                      onTap: () => setState(() => _familyBirthdate = null),
                      child: Icon(Icons.close, size: 16, color: context.textSecondary),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            key: const Key('family_phone_field'),
            controller: _familyPhoneController,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: 'Contact / Emergency Phone',
              hintText: 'e.g. +63 917 123 4567',
              filled: true,
              fillColor: context.surfaceCard,
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            key: const Key('family_id_number_field'),
            controller: _familyIdNumberController,
            decoration: InputDecoration(
              labelText: 'ID / Insurance / PhilHealth No.',
              hintText: 'e.g. 12-345678901-2',
              filled: true,
              fillColor: context.surfaceCard,
            ),
          ),
          const SizedBox(height: 10),
          TextFormField(
            key: const Key('family_medical_notes_field'),
            controller: _familyMedicalNotesController,
            decoration: InputDecoration(
              labelText: 'Medical Notes & Allergies',
              hintText: 'e.g. Penicillin allergy, primary doctor...',
              filled: true,
              fillColor: context.surfaceCard,
            ),
            maxLines: 2,
          ),
        ],
      ),
    );
  }

  Widget _buildConditionDropdown() {
    return DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: _condition,
      decoration: const InputDecoration(labelText: 'Condition'),
      items: const [
        DropdownMenuItem(value: 'Mint', child: Text('Mint', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(value: 'Good', child: Text('Good', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(value: 'Fair', child: Text('Fair', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(
          value: 'Needs Repair',
          child: Text('Needs Repair', overflow: TextOverflow.ellipsis),
        ),
      ],
      onChanged: (val) {
        if (val != null) setState(() => _condition = val);
      },
    );
  }

  Widget _buildAcquisitionSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 95,
              child: DropdownButtonFormField<String>(
                initialValue: _selectedCurrency,
                isDense: true,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Currency',
                  contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                ),
                items: _currencies
                    .map((c) => DropdownMenuItem(
                          value: c,
                          child: Text(c, style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _selectedCurrency = val);
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: const [ThousandsSeparatorInputFormatter()],
                decoration: InputDecoration(
                  labelText: 'Purchase Amount ($_selectedCurrency)',
                  hintText: 'e.g. 45,000',
                ),
                validator: (val) {
                  if (val != null && val.trim().isNotEmpty) {
                    final parsedMinor = CurrencyFormatter.parseMajorToMinor(val);
                    if (parsedMinor == null) {
                      return 'Enter a valid non-negative amount';
                    }
                  }
                  return null;
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _buildCollapsibleWarrantyAndNotes(context),
      ],
    );
  }

  Widget _buildCollapsibleWarrantyAndNotes(BuildContext context) {
    final hasData = _purchaseDate != null ||
        _warrantyExpiryDate != null ||
        _descriptionController.text.trim().isNotEmpty;
    final isExpanded = _isWarrantyAndNotesExpanded || hasData;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _isWarrantyAndNotesExpanded = !isExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(Icons.verified_user_outlined, size: 16, color: context.brandAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Warranty, Dates & Notes',
                      style: AppTypography.cardTitle.copyWith(fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (hasData) ...[
                    const SizedBox(width: 6),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: context.brandAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                    size: 20,
                    color: context.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                children: [
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            side: BorderSide(color: context.borderSubtle),
                          ),
                          onPressed: _pickPurchaseDate,
                          icon: const Icon(Icons.calendar_today_outlined, size: 14),
                          label: Text(
                            _purchaseDate == null
                                ? 'Purchase Date'
                                : 'Pur: ${_formatDate(_purchaseDate!)}',
                            style: const TextStyle(fontSize: 11),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (_purchaseDate != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.clear, size: 16),
                          tooltip: 'Clear Purchase Date',
                          onPressed: () => setState(() => _purchaseDate = null),
                        ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            side: BorderSide(color: context.borderSubtle),
                          ),
                          onPressed: _pickWarrantyExpiryDate,
                          icon: const Icon(Icons.verified_user_outlined, size: 14),
                          label: Text(
                            _warrantyExpiryDate == null
                                ? 'Warranty Expiry'
                                : 'War: ${_formatDate(_warrantyExpiryDate!)}',
                            style: const TextStyle(fontSize: 11),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (_warrantyExpiryDate != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.clear, size: 16),
                          tooltip: 'Clear Warranty Expiry Date',
                          onPressed: () => setState(() => _warrantyExpiryDate = null),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _descriptionController,
                    decoration: const InputDecoration(
                      labelText: 'Notes / Description',
                      hintText: 'Archival details, warranty terms, condition notes',
                      isDense: true,
                    ),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCustomFieldsSection(BuildContext context) {
    final isExpanded = _isCustomFieldsExpanded || _customFields.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: context.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.tune_outlined, size: 16, color: context.brandAccent),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Custom Fields (${_customFields.length})',
                          style: AppTypography.cardTitle.copyWith(fontSize: 13),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () {
                    setState(() {
                      _isCustomFieldsExpanded = true;
                      _addCustomField();
                    });
                  },
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('+ Add Custom Field', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          if (isExpanded && _customFields.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                children: [
                  for (int i = 0; i < _customFields.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextFormField(
                            controller: _customFields[i].keyController,
                            decoration: const InputDecoration(
                              labelText: 'Field Label',
                              hintText: 'e.g. Color',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: TextFormField(
                            controller: _customFields[i].valueController,
                            decoration: const InputDecoration(
                              labelText: 'Field Value',
                              hintText: 'e.g. Walnut',
                              isDense: true,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 20),
                          tooltip: 'Remove Custom Field',
                          onPressed: () => _removeCustomField(i),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

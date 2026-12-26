import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/amount_input.dart';
import '../../core/error_messages.dart';
import '../../data/money_repository.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/widgets/app_form_page.dart';
import '../../shared/widgets/app_state_widgets.dart';
import 'account_types.dart';

/// Opens the form for adding an account (Nagad, Rocket, a bank account).
/// [existingNames] are the names already in use, archived ones included.
Future<bool?> showAccountCreateSheet({
  required BuildContext context,
  required List<String> existingNames,
  MoneyDataSource? dataSource,
}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (context) => AccountCreateSheet(
        existingNames: existingNames,
        dataSource: dataSource,
      ),
    ),
  );
}

class AccountCreateSheet extends StatefulWidget {
  const AccountCreateSheet({
    super.key,
    this.existingNames = const [],
    this.dataSource,
  });

  final List<String> existingNames;
  final MoneyDataSource? dataSource;

  @override
  State<AccountCreateSheet> createState() => _AccountCreateSheetState();
}

class _AccountCreateSheetState extends State<AccountCreateSheet> {
  static const _defaultType = 'wallet';

  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _balanceController = TextEditingController();
  String _type = _defaultType;
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  bool _hasUnsavedChanges() {
    return _nameController.text.trim().isNotEmpty ||
        _balanceController.text.trim().isNotEmpty ||
        _type != _defaultType;
  }

  String? _validateName(String? value) {
    final name = (value ?? '').trim();
    if (name.isEmpty) return 'Enter an account name';
    final taken = widget.existingNames.any((existing) {
      return existing.trim().toLowerCase() == name.toLowerCase();
    });
    if (taken) return 'You already have an account with this name';
    return null;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await (widget.dataSource ?? MoneyRepository(Supabase.instance.client))
          .createAccount(
            name: _nameController.text.trim(),
            type: _type,
            openingBalance: parseAmount(_balanceController.text) ?? 0,
          );

      if (mounted) Navigator.of(context).pop(true);
    } on AuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = 'Could not add account. ${friendlyErrorMessage(error)}',
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = accountTypeColor(_type, palette);

    return AppFormPage(
      title: 'Add Account',
      accent: color,
      isSaving: _isSaving,
      hasUnsavedChanges: _hasUnsavedChanges,
      child: Form(
        key: _formKey,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: appFormContentPadding(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppFormHeader(
                      title: 'Add Account',
                      subtitle: 'A wallet, card or bank account you use',
                      icon: accountTypeIcon(_type),
                      color: color,
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      key: const ValueKey('account-name-field'),
                      controller: _nameController,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Account name',
                        hintText: 'Nagad, Rocket, City Bank',
                        prefixIcon: Icon(Icons.edit_outlined),
                      ),
                      validator: _validateName,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Type',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final type in accountTypes)
                          ChoiceChip(
                            key: ValueKey('account-type-$type'),
                            selected: _type == type,
                            showCheckmark: false,
                            avatar: Icon(
                              accountTypeIcon(type),
                              size: 18,
                              color: accountTypeColor(type, palette),
                            ),
                            label: Text(accountTypeLabel(type)),
                            onSelected: _isSaving
                                ? null
                                : (_) => setState(() => _type = type),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      accountTypeExample(_type),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const ValueKey('account-opening-balance-field'),
                      controller: _balanceController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      textInputAction: TextInputAction.done,
                      decoration: const InputDecoration(
                        labelText: 'Money in it now',
                        hintText: 'Optional',
                        helperText: 'Saved as a balance adjustment',
                        prefixText: '\u09F3 ',
                        prefixIcon: Icon(Icons.payments_outlined),
                      ),
                      validator: (value) => validateAmount(
                        value,
                        required: false,
                        allowZero: true,
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      AppInlineNotice(
                        icon: Icons.error_outline,
                        message: _error!,
                        color: palette.rose,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            AppFormActionBar(
              accent: color,
              saveLabel: 'Add Account',
              isSaving: _isSaving,
              onCancel: () => Navigator.of(context).maybePop(false),
              onSave: _save,
            ),
          ],
        ),
      ),
    );
  }
}

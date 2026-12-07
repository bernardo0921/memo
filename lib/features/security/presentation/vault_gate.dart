import 'package:material_ui/material_ui.dart';

import '../../../core/security/vault_cipher.dart';

class VaultGate extends StatefulWidget {
  const VaultGate({
    required this.isSetup,
    required this.migratingExistingData,
    required this.onSubmit,
    super.key,
  });

  final bool isSetup;
  final bool migratingExistingData;
  final Future<void> Function(String password) onSubmit;

  @override
  State<VaultGate> createState() => _VaultGateState();
}

class _VaultGateState extends State<VaultGate> {
  final _passwordController = TextEditingController();
  final _confirmationController = TextEditingController();
  bool _isSubmitting = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmationController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final password = _passwordController.text;
    if (widget.isSetup) {
      if (password.length < 12) {
        setState(
          () => _error = 'Choose a password with at least 12 characters.',
        );
        return;
      }
      if (password != _confirmationController.text) {
        setState(() => _error = 'The passwords do not match.');
        return;
      }
    } else if (password.isEmpty) {
      setState(() => _error = 'Enter your password to unlock Memo.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });
    try {
      await widget.onSubmit(password);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = switch (error) {
          IncorrectVaultPassword() => 'That password is incorrect.',
          InvalidVaultFile() =>
            'The encrypted journal file is damaged or unsupported.',
          _ => 'Memo could not open the local journal: $error',
        };
      });
    } finally {
      if (mounted) {
        _passwordController.clear();
        _confirmationController.clear();
        setState(() => _isSubmitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final heading = widget.isSetup ? 'Protect your journal' : 'Welcome back';
    final description = widget.isSetup
        ? 'Create a password to encrypt your diary on this device.'
        : 'Enter your password to unlock your encrypted diary.';

    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F4),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              color: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xFFE8E9E2)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(30),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.lock_outline_rounded,
                      color: Color(0xFF536B55),
                      size: 38,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      heading,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF252923),
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFF7C8179),
                        height: 1.5,
                      ),
                    ),
                    if (widget.isSetup) ...[
                      const SizedBox(height: 16),
                      Text(
                        widget.migratingExistingData
                            ? 'Your existing journal will be encrypted in place.'
                            : 'Your diary is encrypted with this password.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFF536B55),
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                    ],
                    const SizedBox(height: 22),
                    TextField(
                      controller: _passwordController,
                      autofocus: true,
                      obscureText: !_showPassword,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showPassword
                              ? 'Hide password'
                              : 'Show password',
                          onPressed: () =>
                              setState(() => _showPassword = !_showPassword),
                          icon: Icon(
                            _showPassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                        ),
                      ),
                    ),
                    if (widget.isSetup) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _confirmationController,
                        obscureText: !_showPassword,
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Confirm password',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: Color(0xFF9A4138),
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _isSubmitting ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF536B55),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      child: _isSubmitting
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              widget.isSetup
                                  ? 'Encrypt and continue'
                                  : 'Unlock',
                            ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'There is no password reset. If you forget this password, the encrypted diary cannot be recovered.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFF7C8179),
                        fontSize: 11,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

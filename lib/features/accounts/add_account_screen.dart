import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive/hive.dart';

import '../../models/xtream_account_model.dart';
import '../../services/xtream_service.dart';

// Pantalla para registrar una nueva cuenta Xtream.
// Contiene formulario, validaciones básicas y acción de guardado (placeholder).
class AddAccountScreen extends StatefulWidget {
	const AddAccountScreen({super.key});

	@override
	State<AddAccountScreen> createState() => _AddAccountScreenState();
}

class _AddAccountScreenState extends State<AddAccountScreen> {
	// Clave del formulario para ejecutar validaciones globales.
	final _formKey = GlobalKey<FormState>();
	final XtreamService _xtreamService = const XtreamService();
	final ScrollController _scrollController = ScrollController();
	bool _isLoading = false;
	bool _formVisible = false;

	// Controladores para leer/gestionar el texto de cada campo.
	final _nameController = TextEditingController();
	final _urlController = TextEditingController();
	final _usernameController = TextEditingController();
	final _passwordController = TextEditingController();
	final _nameFocusNode = FocusNode();
	final _urlFocusNode = FocusNode();
	final _usernameFocusNode = FocusNode();
	final _passwordFocusNode = FocusNode();
	final _saveFocusNode = FocusNode();

	List<FocusNode> get _orderedFocusNodes => [
		_nameFocusNode,
		_urlFocusNode,
		_usernameFocusNode,
		_passwordFocusNode,
		_saveFocusNode,
	];

	@override
	void initState() {
		super.initState();
		for (final focusNode in _orderedFocusNodes) {
			focusNode.addListener(_scrollToFocusedField);
		}
		WidgetsBinding.instance.addPostFrameCallback((_) {
			if (!mounted) return;
			setState(() => _formVisible = true);
		});
	}

	void _scrollToFocusedField() {
		if (!_scrollController.hasClients) return;

		final focusedIndex = _orderedFocusNodes.indexWhere((node) => node.hasFocus);
		if (focusedIndex == -1) return;

		final targetOffset = (focusedIndex * 88).toDouble();
		final maxOffset = _scrollController.position.maxScrollExtent;
		_scrollController.animateTo(
			targetOffset.clamp(0, maxOffset),
			duration: const Duration(milliseconds: 180),
			curve: Curves.easeOut,
		);
	}

	void _moveFocus(int direction) {
		final currentIndex = _orderedFocusNodes.indexWhere((node) => node.hasFocus);
		final baseIndex = currentIndex == -1 ? 0 : currentIndex;
		final nextIndex = (baseIndex + direction).clamp(0, _orderedFocusNodes.length - 1);
		_orderedFocusNodes[nextIndex].requestFocus();
	}

	@override
	void dispose() {
		// Liberamos controladores para evitar fugas de memoria.
		for (final focusNode in _orderedFocusNodes) {
			focusNode.removeListener(_scrollToFocusedField);
			focusNode.dispose();
		}
		_scrollController.dispose();
		_nameController.dispose();
		_urlController.dispose();
		_usernameController.dispose();
		_passwordController.dispose();
		super.dispose();
	}

	// Acción del botón Guardar.
	// Valida, consulta credenciales en Xtream y guarda en Hive si son correctas.
	Future<void> _onSave() async {
		if (!_formKey.currentState!.validate()) {
			return;
		}

		setState(() => _isLoading = true);

		final account = XtreamAccount(
			id: DateTime.now().millisecondsSinceEpoch.toString(),
			name: _nameController.text.trim(),
			serverUrl: _urlController.text.trim(),
			username: _usernameController.text.trim(),
			password: _passwordController.text.trim(),
		);
		final isValid = await _xtreamService.validateAccount(account);

		if (!mounted) return;
		setState(() => _isLoading = false);

		if (!isValid) {
			ScaffoldMessenger.of(context).showSnackBar(
				const SnackBar(content: Text('Credenciales inválidas')),
			);
			// Devuelve el foco al campo contraseña para permitir corregir rápido.
			_passwordController.selection = TextSelection(
				baseOffset: 0,
				extentOffset: _passwordController.text.length,
			);
			_passwordFocusNode.requestFocus();
			_scrollToFocusedField();
			return;
		}

		final box = Hive.box<XtreamAccount>('accounts');
		await box.add(account);

		if (!mounted) return;
		Navigator.pop(context);
	}

	// Validador genérico para campos obligatorios.
	String? _requiredValidator(String? value, String label) {
		if (value == null || value.trim().isEmpty) {
			return '$label es obligatorio';
		}
		return null;
	}

	// Validador específico de URL:
	// - Revisa que no esté vacía.
	// - Revisa formato URI y esquema http/https.
	String? _urlValidator(String? value) {
		final requiredMessage = _requiredValidator(value, 'URL');
		if (requiredMessage != null) return requiredMessage;

		final parsed = Uri.tryParse(value!.trim());
		final isValid = parsed != null &&
				parsed.hasScheme &&
				(parsed.scheme == 'http' || parsed.scheme == 'https') &&
				parsed.host.isNotEmpty;

		if (!isValid) {
			return 'Ingresa una URL válida (http/https)';
		}

		return null;
	}

	@override
	Widget build(BuildContext context) {
		return Scaffold(
			backgroundColor: const Color(0xFF0D0D0D),
			appBar: AppBar(title: const Text('Agregar cuenta')),
			body: SafeArea(
				child: Shortcuts(
					shortcuts: {
						LogicalKeySet(LogicalKeyboardKey.arrowDown): const NextFocusIntent(),
						LogicalKeySet(LogicalKeyboardKey.arrowUp): const PreviousFocusIntent(),
					},
					child: Actions(
						actions: {
							NextFocusIntent: CallbackAction<NextFocusIntent>(
								onInvoke: (_) {
									_moveFocus(1);
									return null;
								},
							),
							PreviousFocusIntent: CallbackAction<PreviousFocusIntent>(
								onInvoke: (_) {
									_moveFocus(-1);
									return null;
								},
							),
						},
						child: FocusTraversalGroup(
							policy: OrderedTraversalPolicy(),
							child: AbsorbPointer(
								absorbing: _isLoading,
								child: AnimatedSlide(
									offset: _formVisible ? Offset.zero : const Offset(0, 0.06),
									duration: const Duration(milliseconds: 350),
									curve: Curves.easeOutCubic,
									child: AnimatedOpacity(
										opacity: _formVisible ? 1 : 0,
										duration: const Duration(milliseconds: 280),
										child: Form(
											key: _formKey,
											autovalidateMode: AutovalidateMode.onUserInteraction,
											child: ListView(
												controller: _scrollController,
												padding: const EdgeInsets.all(16),
												children: [
													FocusTraversalOrder(
														order: const NumericFocusOrder(1),
														child: TextFormField(
															controller: _nameController,
															focusNode: _nameFocusNode,
															autofocus: true,
															textInputAction: TextInputAction.next,
															onFieldSubmitted: (_) => _urlFocusNode.requestFocus(),
															decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Ej: Cuenta principal'),
															validator: (value) => _requiredValidator(value, 'Nombre'),
														),
													),
													const SizedBox(height: 12),
													FocusTraversalOrder(
														order: const NumericFocusOrder(2),
														child: TextFormField(
															controller: _urlController,
															focusNode: _urlFocusNode,
															textInputAction: TextInputAction.next,
															onFieldSubmitted: (_) => _usernameFocusNode.requestFocus(),
															keyboardType: TextInputType.url,
															decoration: const InputDecoration(labelText: 'URL', hintText: 'https://mi-servidor.com'),
															validator: _urlValidator,
														),
													),
													const SizedBox(height: 12),
													FocusTraversalOrder(
														order: const NumericFocusOrder(3),
														child: TextFormField(
															controller: _usernameController,
															focusNode: _usernameFocusNode,
															textInputAction: TextInputAction.next,
															onFieldSubmitted: (_) => _passwordFocusNode.requestFocus(),
															decoration: const InputDecoration(labelText: 'Usuario', hintText: 'Ingresa tu usuario'),
															validator: (value) => _requiredValidator(value, 'Usuario'),
														),
													),
													const SizedBox(height: 12),
													FocusTraversalOrder(
														order: const NumericFocusOrder(4),
														child: TextFormField(
															controller: _passwordController,
															focusNode: _passwordFocusNode,
															obscureText: true,
															textInputAction: TextInputAction.next,
															onFieldSubmitted: (_) => _saveFocusNode.requestFocus(),
															decoration: const InputDecoration(labelText: 'Contraseña', hintText: 'Ingresa tu contraseña'),
															validator: (value) => _requiredValidator(value, 'Contraseña'),
														),
													),
													const SizedBox(height: 24),
													FocusTraversalOrder(
														order: const NumericFocusOrder(5),
														child: SizedBox(
															height: 50,
															child: ElevatedButton(
																focusNode: _saveFocusNode,
																onPressed: _isLoading ? null : _onSave,
																style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF008C), foregroundColor: Colors.white),
																child: AnimatedSwitcher(
																	duration: const Duration(milliseconds: 220),
																	switchInCurve: Curves.easeOut,
																	switchOutCurve: Curves.easeIn,
																	child: _isLoading
																		? const SizedBox(
																			key: ValueKey('loading'),
																			height: 22,
																			width: 22,
																			child: CircularProgressIndicator(
																				strokeWidth: 2.5,
																				valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
																			),
																		)
																		: const Text('Guardar', key: ValueKey('save')),
																),
															),
														),
													),
													if (_isLoading) ...[
														const SizedBox(height: 12),
														const Center(child: Text('Validando cuenta...', style: TextStyle(color: Colors.white70))),
													],
												],
											),
										),
									),
								),
							),
						),
					),
				),
			),
		);
	}
}

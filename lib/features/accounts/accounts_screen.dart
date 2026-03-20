import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../../models/xtream_account_model.dart';
import 'add_account_screen.dart';
import '../home/home_screen_with_movies.dart';

class AccountsScreen extends StatefulWidget {
	const AccountsScreen({super.key});

	@override
	State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
	bool _contentVisible = false;

	@override
	void initState() {
		super.initState();
		WidgetsBinding.instance.addPostFrameCallback((_) {
			if (!mounted) return;
			setState(() => _contentVisible = true);
		});
	}

	@override
	Widget build(BuildContext context) {
		final box = Hive.box<XtreamAccount>('accounts');

		return Scaffold(
			backgroundColor: const Color(0xFF000000),
			appBar: AppBar(
				backgroundColor: const Color(0xFFFF008C),
				title: const Text(
					'GOOTV - Cuentas',
					style: TextStyle(
						color: Colors.white,
						fontWeight: FontWeight.w700,
					),
				),
			),
			floatingActionButton: TweenAnimationBuilder<double>(
				tween: Tween(begin: 0, end: _contentVisible ? 1 : 0),
				duration: const Duration(milliseconds: 420),
				curve: Curves.easeOutBack,
				builder: (context, t, child) => Transform.scale(
					scale: t,
					child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
				),
				child: FloatingActionButton.extended(
					backgroundColor: const Color(0xFFFF0080),
					icon: const Icon(Icons.add),
					label: const Text('Agregar'),
					onPressed: () {
						Navigator.push(
							context,
							MaterialPageRoute(
								builder: (_) => const AddAccountScreen(),
							),
						);
					},
				),
			),
			body: ValueListenableBuilder(
				valueListenable: box.listenable(),
				builder: (context, Box<XtreamAccount> accountsBox, _) {
					final accounts = accountsBox.values.toList();

					if (accounts.isEmpty) {
						return AnimatedOpacity(
							opacity: _contentVisible ? 1 : 0,
							duration: const Duration(milliseconds: 350),
							child: const Center(
								child: Text(
									'No hay cuentas agregadas',
									style: TextStyle(color: Colors.white70),
								),
							),
						);
					}

					return AnimatedSlide(
						offset: _contentVisible ? Offset.zero : const Offset(0, 0.06),
						duration: const Duration(milliseconds: 380),
						curve: Curves.easeOutCubic,
						child: AnimatedOpacity(
							opacity: _contentVisible ? 1 : 0,
							duration: const Duration(milliseconds: 300),
							child: ListView.builder(
						padding: const EdgeInsets.all(16),
						itemCount: accounts.length,
						itemBuilder: (context, index) {
							final account = accounts[index];

							return AnimatedContainer(
								duration: Duration(milliseconds: 180 + (index * 25)),
								margin: const EdgeInsets.only(bottom: 12),
								child: Material(
									color: const Color(0xFF151515),
									borderRadius: BorderRadius.circular(14),
									child: InkWell(
										borderRadius: BorderRadius.circular(14),
										onTap: () {
											Navigator.push(
												context,
												MaterialPageRoute(
													builder: (_) => HomeScreenWithMovies(account: account),
												),
											);
										},
										child: Container(
											decoration: BoxDecoration(
												borderRadius: BorderRadius.circular(14),
												border: Border.all(color: Colors.white10),
											),
											child: ListTile(
												leading: const CircleAvatar(
													backgroundColor: Color(0x22FF008C),
													child: Icon(Icons.tv, color: Color(0xFFFF4FB4)),
												),
												title: Text(
													account.name,
													style: const TextStyle(
														color: Colors.white,
														fontWeight: FontWeight.w700,
													),
												),
												subtitle: Text(
													account.serverUrl,
													maxLines: 1,
													overflow: TextOverflow.ellipsis,
													style: const TextStyle(color: Colors.white70),
												),
												trailing: IconButton(
													icon: const Icon(Icons.delete, color: Colors.redAccent),
													onPressed: () {
														showDialog(
															context: context,
															builder: (_) => AlertDialog(
																title: const Text('Eliminar cuenta'),
																content: const Text('¿Deseas eliminar esta cuenta?'),
																actions: [
																	TextButton(
																		onPressed: () => Navigator.pop(context),
																		child: const Text('Cancelar'),
																	),
																	TextButton(
																		onPressed: () {
																			accountsBox.deleteAt(index);
																			Navigator.pop(context);
																		},
																		child: const Text('Eliminar'),
																	),
																],
															),
														);
													},
												),
											),
										),
									),
								),
							);
						},
							),
						),
					);
				},
			),
		);
	}
}

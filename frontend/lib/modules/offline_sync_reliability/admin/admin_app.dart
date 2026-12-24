import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../app/theme.dart';
import 'admin_shell.dart';
import '../../../l10n/catalog.dart';

GoRouter buildAdminRouter({String? ticketId}) => GoRouter(
      initialLocation: ticketId == null ? '/' : '/tickets/$ticketId',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const AdminShell()),
        GoRoute(path: '/tickets/:id', builder: (_, s) => AdminShell(selectedId: s.pathParameters['id'])),
      ],
    );

/// Platform support console (web). Separate from the shop app, same code base.
class SupportConsoleApp extends StatefulWidget {
  const SupportConsoleApp({super.key});

  @override
  State<SupportConsoleApp> createState() => _SupportConsoleAppState();
}

class _SupportConsoleAppState extends State<SupportConsoleApp> {
  final _router = buildAdminRouter();

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: tx('Support Console · Medical Store'),
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        routerConfig: _router,
      );
}

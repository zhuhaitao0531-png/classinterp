import 'package:material_ui/material_ui.dart';

import 'app_settings.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await AppSettings.load();
  runApp(ClassInterpApp(settings: settings));
}

class ClassInterpApp extends StatefulWidget {
  final AppSettings settings;
  const ClassInterpApp({super.key, required this.settings});
  @override
  State<ClassInterpApp> createState() => _ClassInterpAppState();
}

class _ClassInterpAppState extends State<ClassInterpApp> {
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '课堂同传',
      debugShowCheckedModeBanner: false,
      themeMode: widget.settings.dark ? ThemeMode.dark : ThemeMode.light,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: HomePage(
        settings: widget.settings,
        onThemeChanged: () => setState(() {}),
      ),
    );
  }
}

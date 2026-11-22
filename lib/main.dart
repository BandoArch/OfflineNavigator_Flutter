import 'package:material_ui/material_ui.dart';
import 'package:offline_navigator/features/map_viewing/library_home.dart';

void main() => runApp(const OfflineNavigatorApp());

class OfflineNavigatorApp extends StatelessWidget {
  const OfflineNavigatorApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Offline Navigator',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF176B63),
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: const Color(0xFFF5F8F6),
    ),
    home: const LibraryHome(),
  );
}

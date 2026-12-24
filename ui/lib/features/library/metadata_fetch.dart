import 'package:material_ui/material_ui.dart';

/// Stub; Task 7 replaces it with the metadata search page. Pops true when details were applied.
class MetadataSearchPage extends StatelessWidget {
  const MetadataSearchPage({super.key, required this.bookId, required this.title, this.author});

  final int bookId;
  final String title;
  final String? author;

  @override
  Widget build(BuildContext context) => const Scaffold();
}

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../common/editor_environment.dart';
import '../common/project_store.dart';

/// The screen of the editor's projects: each by name, and the way to make a new one.
class ProjectsScreen extends StatefulWidget {
  /// A screen that opens a project through [onOpen], which answers when the project is closed
  /// again.
  const ProjectsScreen({super.key, required this.onOpen});

  /// Opens [folder] and answers when it is closed.
  final Future<void> Function(ProjectFolder folder) onOpen;

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  Future<ProjectListing>? _listing;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listing ??= EditorScope.of(context).store.list();
  }

  void _reload() {
    final Future<ProjectListing> listing = EditorScope.of(context).store.list();
    setState(() {
      _listing = listing;
    });
  }

  Future<void> _open(ProjectFolder folder) async {
    await widget.onOpen(folder);
    if (mounted) _reload();
  }

  Future<void> _create() async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (_) => const _NameDialog(),
    );
    if (name == null || !mounted) return;
    final ProjectFolder folder;
    try {
      folder = await EditorScope.of(context).store.create(name);
    } on FileSystemException catch (fault) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$name was not made: ${fault.message}')),
        );
      }
      return;
    }
    if (mounted) await _open(folder);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Projects')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _create,
      icon: const Icon(Icons.add),
      label: const Text('New project'),
    ),
    body: FutureBuilder<ProjectListing>(
      future: _listing,
      builder: (_, AsyncSnapshot<ProjectListing> snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('${snapshot.error}'));
        }
        final ProjectListing? listing = snapshot.data;
        if (listing == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (listing.projects.isEmpty && listing.unreadable.isEmpty) {
          return const Center(child: Text('No projects yet'));
        }
        return ListView(
          children: <Widget>[
            for (final ProjectFolder project in listing.projects)
              ListTile(
                leading: const Icon(Icons.movie_creation),
                title: Text(project.name),
                onTap: () => _open(project),
              ),
            for (final UnreadableProject broken in listing.unreadable)
              ListTile(
                leading: const Icon(Icons.error_outline),
                title: Text('${broken.folder} cannot be read'),
                subtitle: Text(broken.reason),
              ),
          ],
        );
      },
    ),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New project'),
    content: TextField(
      controller: _name,
      autofocus: true,
      decoration: const InputDecoration(labelText: 'Name'),
      onSubmitted: (_) => _finish(),
    ),
    actions: <Widget>[
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _finish, child: const Text('Create')),
    ],
  );

  void _finish() {
    if (_name.text.trim().isNotEmpty) Navigator.of(context).pop(_name.text);
  }
}

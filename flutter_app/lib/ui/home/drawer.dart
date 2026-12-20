import 'package:bsb/ui/about.dart';
import 'package:bsb/ui/annotations/highlights_and_notes_page.dart';
import 'package:bsb/ui/help.dart';
import 'package:bsb/ui/playlists/playlists_page.dart';
import 'package:bsb/ui/reading_plans/reading_plans_page.dart';
import 'package:bsb/ui/settings/settings_page.dart';
import 'package:material_ui/material_ui.dart';

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleTextStyle = (theme.textTheme.bodyLarge ?? const TextStyle())
        .copyWith(fontSize: 20.0);

    return Drawer(
      child: SafeArea(
        top: false,
        child: ListTileTheme.merge(
          titleTextStyle: titleTextStyle,
          child: ListView(
            children: [
              DrawerHeader(
                child: Center(
                  child: ColorFiltered(
                    colorFilter: ColorFilter.mode(
                      theme.colorScheme.onSurface,
                      BlendMode.srcIn,
                    ),
                    child: Image.asset(
                      'assets/images/logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
              ),
              ListTile(
                title: const Text('Highlights & Notes'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const HighlightsAndNotesPage(),
                    ),
                  );
                },
              ),
              ListTile(
                title: const Text('Playlists'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const PlaylistsPage(),
                    ),
                  );
                },
              ),
              ListTile(
                title: const Text('Reading Plans'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const ReadingPlansPage(),
                    ),
                  );
                },
              ),
              ListTile(
                title: const Text('Settings'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const SettingsPage(),
                    ),
                  );
                },
              ),
              ListTile(
                title: const Text('Help'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const HelpPage()),
                  );
                },
              ),
              ListTile(
                title: const Text('About'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const AboutPage()),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

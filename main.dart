import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';

const gold = Color(0xFFD9B866);
const disclaimer =
    'تنبيه: هذا التطبيق مشغّل وسائط فقط، ولا يوفّر أي قنوات أو أفلام أو مسلسلات.';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await SystemChrome.setPreferredOrientations(
      [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  runApp(MaterialApp(
    title: 'Z Tiger',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark(useMaterial3: true)
        .copyWith(scaffoldBackgroundColor: Colors.black),
    builder: (c, child) =>
        Directionality(textDirection: TextDirection.rtl, child: child!),
    home: const SourcesPage(),
  ));
}

class Item {
  Item(this.name, this.url, this.group, this.logo);
  final String name, url, group, logo;
  String get type {
    final u = url.toLowerCase();
    if (u.contains('/series/')) return 'series';
    if (u.contains('/movie/') || u.endsWith('.mp4') || u.endsWith('.mkv')) {
      return 'movie';
    }
    return 'live';
  }
}

List<Item> parseM3u(String text) {
  final items = <Item>[];
  String? info;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      info = line;
    } else if (line.isNotEmpty && !line.startsWith('#') && info != null) {
      String attr(String k) =>
          RegExp('$k="([^"]*)"').firstMatch(info!)?.group(1) ?? '';
      // the name follows the first comma that is outside quotes
      final m = RegExp(r'^(?:[^,"]|"[^"]*")*,(.*)$').firstMatch(info);
      items.add(Item(m?.group(1)?.trim() ?? line, line, attr('group-title'),
          attr('tvg-logo')));
      info = null;
    }
  }
  return items;
}

Widget page(String title, Widget body, {Color color = gold}) => Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(title),
        shape: Border(bottom: BorderSide(color: color, width: 3)),
      ),
      body: SafeArea(child: body),
      bottomNavigationBar: const SafeArea(
          child: Padding(
        padding: EdgeInsets.all(4),
        child: Text(disclaimer,
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
      )),
    );

class SourcesPage extends StatefulWidget {
  const SourcesPage({super.key});
  @override
  State<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends State<SourcesPage> {
  final name = TextEditingController(), url = TextEditingController();
  List<Map<String, dynamic>> sources = [];
  String deviceId = '';
  bool loading = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    var id = p.getString('deviceId');
    if (id == null) {
      final r = Random.secure();
      id = List.generate(
              6, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
          .join(':')
          .toUpperCase();
      await p.setString('deviceId', id);
    }
    if (!mounted) return;
    setState(() {
      deviceId = id!;
      sources = (jsonDecode(p.getString('sources') ?? '[]') as List)
          .cast<Map<String, dynamic>>();
    });
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('sources', jsonEncode(sources));
  }

  Future<void> add() async {
    if (name.text.trim().isEmpty || !url.text.trim().startsWith('http')) {
      message('اكتب اسماً ورابطاً يبدأ بـ http');
      return;
    }
    setState(() => sources.add(
        {'name': name.text.trim(), 'url': url.text.trim()}));
    await save();
    name.clear();
    url.clear();
  }

  void message(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> open(Map<String, dynamic> s) async {
    setState(() => loading = true);
    try {
      final res = await http
          .get(Uri.parse(s['url'] as String))
          .timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) throw Exception();
      final items =
          parseM3u(utf8.decode(res.bodyBytes, allowMalformed: true));
      if (items.isEmpty) throw Exception();
      if (!mounted) return;
      Navigator.push(context,
          MaterialPageRoute(builder: (_) => HomePage(items: items)));
    } catch (_) {
      if (mounted) message('تعذّر فتح القائمة. تحقق من الرابط والإنترنت.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => page(
        'Z Tiger · قوائم M3U',
        loading
            ? const Center(child: CircularProgressIndicator(color: gold))
            : ListView(padding: const EdgeInsets.all(16), children: [
                for (final s in sources)
                  Card(
                    child: ListTile(
                      title: Text(s['name'] as String),
                      onTap: () => open(s),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () {
                          setState(() => sources.remove(s));
                          save();
                        },
                      ),
                    ),
                  ),
                TextField(
                    controller: name,
                    decoration:
                        const InputDecoration(labelText: 'اسم القائمة')),
                TextField(
                    controller: url,
                    textDirection: TextDirection.ltr,
                    decoration:
                        const InputDecoration(labelText: 'رابط M3U')),
                const SizedBox(height: 12),
                FilledButton(
                    onPressed: add, child: const Text('إضافة القائمة')),
                const SizedBox(height: 12),
                Text('معرّف الجهاز: $deviceId', textAlign: TextAlign.center),
              ]),
      );
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.items});
  final List<Item> items;

  @override
  Widget build(BuildContext context) {
    Widget section(String title, String type, Color color) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: InkWell(
              onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ListPage(
                          title: title,
                          color: color,
                          grid: type != 'live',
                          items: items
                              .where((i) => i.type == type)
                              .toList()))),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF17140E),
                  border: Border(bottom: BorderSide(color: color, width: 8)),
                ),
                child: Text(title, style: const TextStyle(fontSize: 30)),
              ),
            ),
          ),
        );
    return page(
        'Z Tiger',
        Row(children: [
          section('المباشر', 'live', const Color(0xFFC8102E)),
          section('الأفلام', 'movie', const Color(0xFF1F5FD1)),
          section('المسلسلات', 'series', const Color(0xFF138A5E)),
        ]));
  }
}

class ListPage extends StatefulWidget {
  const ListPage(
      {super.key,
      required this.title,
      required this.color,
      required this.grid,
      required this.items});
  final String title;
  final Color color;
  final bool grid;
  final List<Item> items;
  @override
  State<ListPage> createState() => _ListPageState();
}

class _ListPageState extends State<ListPage> {
  String query = '';

  void play(Item i) => Navigator.push(
      context, MaterialPageRoute(builder: (_) => PlayerPage(item: i)));

  Widget logo(Item i) => i.logo.isEmpty
      ? const Icon(Icons.tv, color: gold)
      : Image.network(i.logo,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Icon(Icons.tv, color: gold));

  @override
  Widget build(BuildContext context) {
    final list = widget.items
        .where((i) => i.name.toLowerCase().contains(query.toLowerCase()))
        .toList();
    return page(
      widget.title,
      color: widget.color,
      Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
              decoration: const InputDecoration(hintText: 'بحث'),
              onChanged: (v) => setState(() => query = v)),
        ),
        Expanded(
          child: widget.grid
              ? GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate:
                      const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 160, childAspectRatio: .75),
                  itemCount: list.length,
                  itemBuilder: (_, n) => Card(
                    child: InkWell(
                      onTap: () => play(list[n]),
                      child: Column(children: [
                        Expanded(child: logo(list[n])),
                        Text(list[n].name,
                            maxLines: 2, overflow: TextOverflow.ellipsis),
                      ]),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (_, n) => ListTile(
                    leading: SizedBox(width: 48, child: logo(list[n])),
                    title: Text(list[n].name),
                    subtitle: Text(list[n].group),
                    onTap: () => play(list[n]),
                  ),
                ),
        ),
      ]),
    );
  }
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.item});
  final Item item;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final player = Player();
  late final controller = VideoController(player);

  @override
  void initState() {
    super.initState();
    player.open(Media(widget.item.url));
  }

  @override
  void dispose() {
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            backgroundColor: Colors.black, title: Text(widget.item.name)),
        body: Center(child: Video(controller: controller)),
      );
}

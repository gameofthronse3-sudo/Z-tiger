import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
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
  var extGroup = '';
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      info = line;
      extGroup = '';
    } else if (line.startsWith('#EXTGRP:')) {
      extGroup = line.substring(8).trim();
    } else if (line.isNotEmpty && !line.startsWith('#') && info != null) {
      String attr(String k) {
        final a = RegExp('$k=(?:"([^"]*)"|([^\\s",]+))', caseSensitive: false)
            .firstMatch(info!);
        return (a?.group(1) ?? a?.group(2) ?? '').trim();
      }
      // the name follows the first comma that is outside quotes
      final m = RegExp(r'^(?:[^,"]|"[^"]*")*,(.*)$').firstMatch(info);
      items.add(Item(m?.group(1)?.trim() ?? line, line, attr('group-title').isEmpty
          ? extGroup
          : attr('group-title'),
          attr('tvg-logo').isEmpty ? attr('logo') : attr('tvg-logo')));
      info = null;
    }
  }
  return items;
}

List<Item> parseBytes(List<int> bytes) =>
    parseM3u(utf8.decode(bytes, allowMalformed: true));

File cacheFile(String url) => File(
    '${Directory.systemTemp.path}/m3u_${base64Url.encode(utf8.encode(url)).hashCode}.m3u');

// Xtream links: the "m3u_plus" type carries groups and posters
String fullUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.path.endsWith('get.php')) return url;
  return u.replace(queryParameters: {
    ...u.queryParameters,
    'type': 'm3u_plus'
  }).toString();
}

Future<List<Item>> loadList(String link, {bool refresh = false}) async {
  final url = fullUrl(link);
  final file = cacheFile(url);
  if (!refresh && await file.exists()) {
    final cached = await compute(parseBytes, await file.readAsBytes());
    if (cached.isNotEmpty) return cached;
  }
  final res =
      await http.get(Uri.parse(url)).timeout(const Duration(seconds: 90));
  if (res.statusCode != 200) throw Exception();
  final items = await compute(parseBytes, res.bodyBytes);
  if (items.isEmpty) throw Exception();
  await file.writeAsBytes(res.bodyBytes);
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
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('إضافة قائمة M3U'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'اسم القائمة')),
              TextField(
                  controller: url,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(labelText: 'رابط M3U')),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
          FilledButton(
            child: const Text('إضافة'),
            onPressed: () async {
              if (name.text.trim().isEmpty ||
                  !url.text.trim().startsWith('http')) {
                message('اكتب اسماً ورابطاً يبدأ بـ http');
                return;
              }
              setState(() => sources.add(
                  {'name': name.text.trim(), 'url': url.text.trim()}));
              await save();
              name.clear();
              url.clear();
              if (c.mounted) Navigator.pop(c);
            },
          ),
        ],
      ),
    );
  }

  Widget square(Widget child, VoidCallback onTap) => SizedBox(
        width: 150,
        height: 150,
        child: Card(
          shape: RoundedRectangleBorder(
              side: const BorderSide(color: gold),
              borderRadius: BorderRadius.circular(16)),
          child: InkWell(onTap: onTap, child: child),
        ),
      );

  void message(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> open(Map<String, dynamic> s, {bool refresh = false}) async {
    setState(() => loading = true);
    try {
      final items = await loadList(s['url'] as String, refresh: refresh);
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
            : SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  Wrap(spacing: 12, runSpacing: 12, children: [
                    for (final s in sources)
                      square(
                        Column(children: [
                          Expanded(
                              child: Center(
                                  child: Text(s['name'] as String,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 20)))),
                          Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.refresh),
                                  onPressed: () => open(s, refresh: true),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: () {
                                    setState(() => sources.remove(s));
                                    save();
                                  },
                                ),
                              ]),
                        ]),
                        () => open(s),
                      ),
                    square(
                        const Center(
                            child: Icon(Icons.add, size: 64, color: gold)),
                        add),
                  ]),
                  const SizedBox(height: 16),
                  Text('معرّف الجهاز: $deviceId'),
                ]),
              ),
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
  static const favGroup = '★ المفضلة';
  final groups = <String, List<Item>>{};
  Set<String> favs = {};
  String query = '';
  String selected = favGroup;

  @override
  void initState() {
    super.initState();
    for (final i in widget.items) {
      groups.putIfAbsent(i.group.isEmpty ? 'بدون باقة' : i.group, () => [])
          .add(i);
    }
    if (groups.isNotEmpty) selected = groups.keys.first;
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() => favs = (p.getStringList('favs') ?? []).toSet());
      }
    });
  }

  Future<void> toggleFav(Item i) async {
    setState(() {
      if (!favs.remove(i.url)) favs.add(i.url);
    });
    final p = await SharedPreferences.getInstance();
    await p.setStringList('favs', favs.toList());
  }

  Future<void> play(Item i) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => PlayerPage(item: i)));
    final p = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() => favs = (p.getStringList('favs') ?? []).toSet());
    }
  }

  Widget logo(Item i) => i.logo.isEmpty
      ? const Icon(Icons.tv, color: gold)
      : Image.network(i.logo,
          fit: BoxFit.contain,
          cacheWidth: 200,
          headers: const {'User-Agent': 'VLC/3.0.20 LibVLC/3.0.20'},
          errorBuilder: (_, __, ___) => const Icon(Icons.tv, color: gold));

  Widget star(Item i) => IconButton(
        visualDensity: VisualDensity.compact,
        icon: Icon(favs.contains(i.url) ? Icons.star : Icons.star_border,
            color: gold, size: 20),
        onPressed: () => toggleFav(i),
      );

  @override
  Widget build(BuildContext context) {
    final q = query.toLowerCase();
    final List<Item> list = q.isNotEmpty
        ? widget.items.where((i) => i.name.toLowerCase().contains(q)).toList()
        : selected == favGroup
            ? widget.items.where((i) => favs.contains(i.url)).toList()
            : groups[selected] ?? [];
    final names = [favGroup, ...groups.keys];
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 44,
        backgroundColor: Colors.black,
        shape: Border(bottom: BorderSide(color: widget.color, width: 3)),
        title: TextField(
          style: const TextStyle(fontSize: 15),
          decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              icon: const Icon(Icons.search, color: gold),
              hintText: 'ابحث في ${widget.title}'),
          onChanged: (v) => setState(() => query = v),
        ),
      ),
      body: SafeArea(
        child: Row(children: [
          SizedBox(
            width: 190,
            child: ListView.builder(
              itemCount: names.length,
              itemExtent: 36,
              itemBuilder: (_, n) => InkWell(
                onTap: () => setState(() => selected = names[n]),
                child: Container(
                  alignment: AlignmentDirectional.centerStart,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  color: names[n] == selected
                      ? widget.color.withAlpha(120)
                      : null,
                  child: Text(names[n],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13)),
                ),
              ),
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: widget.grid
                ? GridView.builder(
                    padding: const EdgeInsets.all(6),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 115, childAspectRatio: .62),
                    itemCount: list.length,
                    itemBuilder: (_, n) => Card(
                      margin: const EdgeInsets.all(3),
                      child: InkWell(
                        onTap: () => play(list[n]),
                        child: Column(children: [
                          Expanded(
                              child: Stack(fit: StackFit.expand, children: [
                            logo(list[n]),
                            Align(
                                alignment: Alignment.topRight,
                                child: star(list[n])),
                          ])),
                          Text(list[n].name,
                              maxLines: 2,
                              textAlign: TextAlign.center,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11)),
                        ]),
                      ),
                    ),
                  )
                : ListView.builder(
                    itemCount: list.length,
                    itemExtent: 36,
                    itemBuilder: (_, n) => InkWell(
                      onTap: () => play(list[n]),
                      child: Row(children: [
                        const SizedBox(width: 8),
                        SizedBox(width: 32, height: 28, child: logo(list[n])),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(list[n].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13))),
                        star(list[n]),
                      ]),
                    ),
                  ),
          ),
        ]),
      ),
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
  BoxFit fit = BoxFit.contain;
  double volume = 100, dim = 0;

  Widget sideButtons(IconData up, IconData down, VoidCallback plus,
          VoidCallback minus) =>
      Container(
        decoration: BoxDecoration(
            color: Colors.black38, borderRadius: BorderRadius.circular(24)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          IconButton(icon: Icon(up), onPressed: plus),
          IconButton(icon: Icon(down), onPressed: minus),
        ]),
      );

  void setVolume(double v) {
    volume = v.clamp(0, 100).toDouble();
    player.setVolume(volume);
  }

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    player.open(Media(widget.item.url));
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.item.type == 'live';
    final theme = MaterialVideoControlsThemeData(
      seekGesture: !live,
      volumeGesture: true,
      brightnessGesture: true,
      displaySeekBar: !live,
      seekBarHeight: 5,
      seekBarThumbSize: 18,
      seekBarMargin: const EdgeInsets.fromLTRB(24, 0, 24, 70),
      bottomButtonBarMargin: const EdgeInsets.fromLTRB(24, 0, 24, 30),
      bottomButtonBar:
          live ? const [] : const [MaterialPositionIndicator()],
      topButtonBar: [
        MaterialCustomButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.pop(context)),
        Expanded(
            child: Text(widget.item.name,
                maxLines: 1, overflow: TextOverflow.ellipsis)),
        FavButton(url: widget.item.url),
        MaterialCustomButton(
          icon: const Icon(Icons.aspect_ratio),
          onPressed: () => setState(() => fit =
              fit == BoxFit.contain
                  ? BoxFit.cover
                  : fit == BoxFit.cover
                      ? BoxFit.fill
                      : BoxFit.contain),
        ),
      ],
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: Directionality(
        textDirection: TextDirection.ltr,
        child: MaterialVideoControlsTheme(
          normal: theme,
          fullscreen: theme,
          child: Stack(fit: StackFit.expand, children: [
            Video(key: ValueKey(fit), controller: controller, fit: fit),
            IgnorePointer(
                child: ColoredBox(color: Colors.black.withAlpha(dim.round()))),
            Positioned(
              left: 8,
              top: 0,
              bottom: 0,
              child: Center(
                  child: sideButtons(
                      Icons.brightness_high,
                      Icons.brightness_low,
                      () => setState(() => dim = max(0.0, dim - 30)),
                      () => setState(() => dim = min(180.0, dim + 30)))),
            ),
            Positioned(
              right: 8,
              top: 0,
              bottom: 0,
              child: Center(
                  child: sideButtons(Icons.volume_up, Icons.volume_down,
                      () => setVolume(volume + 10),
                      () => setVolume(volume - 10))),
            ),
          ]),
        ),
      ),
    );
  }
}

class FavButton extends StatefulWidget {
  const FavButton({super.key, required this.url});
  final String url;
  @override
  State<FavButton> createState() => _FavButtonState();
}

class _FavButtonState extends State<FavButton> {
  bool fav = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() =>
            fav = (p.getStringList('favs') ?? []).contains(widget.url));
      }
    });
  }

  Future<void> toggle() async {
    final p = await SharedPreferences.getInstance();
    final favs = (p.getStringList('favs') ?? []).toSet();
    if (!favs.remove(widget.url)) favs.add(widget.url);
    await p.setStringList('favs', favs.toList());
    if (mounted) setState(() => fav = favs.contains(widget.url));
  }

  @override
  Widget build(BuildContext context) => IconButton(
        icon: Icon(fav ? Icons.star : Icons.star_border, color: gold),
        onPressed: toggle,
      );
}

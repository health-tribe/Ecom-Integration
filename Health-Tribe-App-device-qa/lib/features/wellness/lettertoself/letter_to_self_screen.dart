import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LetterToSelfScreen extends StatefulWidget {
  const LetterToSelfScreen({super.key});

  @override
  State<LetterToSelfScreen> createState() => _LetterToSelfScreenState();
}

class _LetterToSelfScreenState extends State<LetterToSelfScreen> {
  static const String _savedLettersKey = 'letter_to_self_saved_letters';
  static const int _maxSavedLetters = 10;

  final TextEditingController _controller = TextEditingController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  String currentQuote = '';
  List<String> savedLetters = [];

  final List<String> quotes = [
    'You are doing better than you think.',
    'Small steps every day lead to big changes.',
    'Be kind to yourself today.',
    'Growth takes time. Keep going.',
    'Your feelings are valid.',
  ];

  @override
  void initState() {
    super.initState();
    currentQuote = quotes[Random().nextInt(quotes.length)];
    _loadExistingLetters();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadExistingLetters() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedLetters = prefs.getStringList(_savedLettersKey);

      if (storedLetters != null && storedLetters.isNotEmpty) {
        if (!mounted) {
          return;
        }
        setState(() {
          savedLetters = List<String>.from(storedLetters);
        });
        return;
      }

      final migratedLetters = await _migrateLegacyFileLetters();
      if (!mounted) {
        return;
      }

      setState(() {
        savedLetters = migratedLetters;
      });
    } catch (e) {
      debugPrint('No existing letters found: $e');
    }
  }

  Future<void> _saveLetter() async {
    final letterText = _controller.text.trim();
    if (letterText.isEmpty) {
      _showSnackBar('The letter is empty...', Colors.orange);
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final updatedLetters = <String>[letterText, ...savedLetters]
        .take(_maxSavedLetters)
        .toList();

    await prefs.setStringList(_savedLettersKey, updatedLetters);

    if (!mounted) {
      return;
    }

    setState(() {
      savedLetters = updatedLetters;
      _controller.clear();
    });

    _showSnackBar('Letter saved to archive.', Colors.blueAccent);
  }

  Future<List<String>> _migrateLegacyFileLetters() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final files = directory
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.txt'))
          .toList()
        ..sort(
          (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
        );

      final migratedLetters = <String>[];
      for (final file in files.take(_maxSavedLetters)) {
        final content = await file.readAsString();
        final trimmed = content.trim();
        if (trimmed.isNotEmpty) {
          migratedLetters.add(trimmed);
        }
      }

      if (migratedLetters.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(_savedLettersKey, migratedLetters);
      }

      return migratedLetters;
    } catch (_) {
      return <String>[];
    }
  }

  void _showSnackBar(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  String _letterPreview(String letter) {
    final singleLine = letter.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.isEmpty) {
      return 'Untitled letter';
    }
    if (singleLine.length <= 42) {
      return singleLine;
    }
    return '${singleLine.substring(0, 42)}...';
  }

  Future<void> _openSavedLetter(String letter) async {
    Navigator.of(context).pop();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Saved Letter'),
        content: SingleChildScrollView(
          child: Text(
            letter,
            style: const TextStyle(fontSize: 15, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Close'),
          ),
          ElevatedButton(
            onPressed: () {
              _controller.text = letter;
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Load in editor'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: const Color(0xFFFBFBFE),
      endDrawer: Drawer(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(30),
            bottomLeft: Radius.circular(30),
          ),
        ),
        child: Column(
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(color: Color(0xFF1E293B)),
              child: Center(
                child: Text(
                  'Your Archive',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            Expanded(
              child: savedLetters.isEmpty
                  ? const Center(child: Text('No letters saved yet.'))
                  : ListView.builder(
                      itemCount: savedLetters.length,
                      itemBuilder: (context, index) {
                        final letter = savedLetters[index];
                        return ListTile(
                          leading: const Icon(
                            Icons.description_outlined,
                            color: Colors.blueAccent,
                          ),
                          title: Text(
                            _letterPreview(letter),
                            style: const TextStyle(fontSize: 14),
                          ),
                          subtitle: Text(
                            letter,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _openSavedLetter(letter),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: Colors.black,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.auto_stories, color: Colors.black, size: 28),
            onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
          ),
          const SizedBox(width: 15),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Write to your\nfuture self',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade200),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.02),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Text(
                '"$currentQuote"',
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
            const SizedBox(height: 25),
            Container(
              height: 350,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.blueAccent.withOpacity(0.1)),
              ),
              child: TextField(
                controller: _controller,
                maxLines: null,
                decoration: const InputDecoration(
                  hintText: 'What are you feeling today?',
                  border: InputBorder.none,
                ),
                style: const TextStyle(fontSize: 17, height: 1.6),
              ),
            ),
            const SizedBox(height: 30),
            SizedBox(
              width: double.infinity,
              height: 55,
              child: ElevatedButton(
                onPressed: _saveLetter,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1E293B),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  elevation: 0,
                ),
                child: const Text(
                  'Save to Archive',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class LanguageInfo {
  final String name;
  final String nativeName;
  final String code;
  final String flag;

  const LanguageInfo({
    required this.name,
    required this.nativeName,
    required this.code,
    required this.flag,
  });
}

class LanguagePage extends ConsumerStatefulWidget {
  const LanguagePage({super.key});

  @override
  ConsumerState<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends ConsumerState<LanguagePage> {
  String _selectedLanguageCode = 'en';
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  final List<LanguageInfo> _languages = const [
    LanguageInfo(name: 'English (US)', nativeName: 'English (US)', code: 'en', flag: '🇺🇸'),
    LanguageInfo(name: 'English (UK)', nativeName: 'English (UK)', code: 'en_GB', flag: '🇬🇧'),
    LanguageInfo(name: 'Spanish', nativeName: 'Español', code: 'es', flag: '🇪🇸'),
    LanguageInfo(name: 'French', nativeName: 'Français', code: 'fr', flag: '🇫🇷'),
    LanguageInfo(name: 'German', nativeName: 'Deutsch', code: 'de', flag: '🇩🇪'),
    LanguageInfo(name: 'Hindi', nativeName: 'हिन्दी', code: 'hi', flag: '🇮🇳'),
    LanguageInfo(name: 'Arabic', nativeName: 'العربية', code: 'ar', flag: '🇸🇦'),
    LanguageInfo(name: 'Chinese', nativeName: '中文', code: 'zh', flag: '🇨🇳'),
    LanguageInfo(name: 'Japanese', nativeName: '日本語', code: 'ja', flag: '🇯🇵'),
  ];

  @override
  void initState() {
    super.initState();
    _loadSelectedLanguage();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSelectedLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString('selected_language_code') ?? 'en';
    setState(() {
      _selectedLanguageCode = code;
    });
  }

  Future<void> _selectLanguage(String code) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_language_code', code);
    setState(() {
      _selectedLanguageCode = code;
    });
    if (mounted) {
      // Highlight the choice with a check/toast and navigate back
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Language updated to ${_languages.firstWhere((l) => l.code == code).name}'),
          duration: const Duration(seconds: 1),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredLanguages = _languages.where((lang) {
      final query = _searchQuery.toLowerCase();
      return lang.name.toLowerCase().contains(query) ||
          lang.nativeName.toLowerCase().contains(query) ||
          lang.code.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF6F5F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F5F2),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF252525),
            size: 22,
          ),
        ),
        title: const Text(
          'Language',
          style: TextStyle(
            color: Color(0xFF242424),
            fontWeight: FontWeight.w700,
            fontSize: 20,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Search Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFEAEAEA)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.02),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: TextField(
                  controller: _searchController,
                  onChanged: (val) {
                    setState(() {
                      _searchQuery = val;
                    });
                  },
                  decoration: InputDecoration(
                    hintText: 'Search language...',
                    hintStyle: const TextStyle(
                      color: Color(0xFFB0B0B0),
                      fontSize: 15,
                    ),
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: Color(0xFF757575),
                      size: 22,
                    ),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, color: Color(0xFF757575), size: 20),
                            onPressed: () {
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                              });
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),

            // Language List
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFEAEAEA)),
                ),
                child: filteredLanguages.isEmpty
                    ? const Center(
                        child: Text(
                          'No languages found',
                          style: TextStyle(
                            color: Color(0xFF8F8F8F),
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      )
                    : ListView.separated(
                        physics: const BouncingScrollPhysics(),
                        itemCount: filteredLanguages.length,
                        separatorBuilder: (context, index) => const Divider(
                          height: 1,
                          thickness: 0.5,
                          color: Color(0xFFEFEFEF),
                          indent: 20,
                          endIndent: 20,
                        ),
                        itemBuilder: (context, index) {
                          final lang = filteredLanguages[index];
                          final isSelected = _selectedLanguageCode == lang.code;
                          final isEnabled = lang.code == 'en'; // Only enable English (US)

                          return InkWell(
                            onTap: isEnabled ? () => _selectLanguage(lang.code) : null,
                            borderRadius: index == 0
                                ? const BorderRadius.vertical(top: Radius.circular(24))
                                : index == filteredLanguages.length - 1
                                    ? const BorderRadius.vertical(bottom: Radius.circular(24))
                                    : BorderRadius.zero,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                              child: Row(
                                children: [
                                  // Flag / Icon indicator
                                  Opacity(
                                    opacity: isEnabled ? 1.0 : 0.4,
                                    child: Text(
                                      lang.flag,
                                      style: const TextStyle(fontSize: 24),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  // Language Names
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          lang.nativeName,
                                          style: TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600,
                                            color: isEnabled
                                                ? const Color(0xFF242424)
                                                : const Color(0xFFB0B0B0),
                                          ),
                                        ),
                                        if (lang.name != lang.nativeName) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            lang.name,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: isEnabled
                                                  ? const Color(0xFF8F8F8F)
                                                  : const Color(0xFFC0C0C0),
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  // Checkmark Icon or "Soon" Badge
                                  if (isSelected && isEnabled)
                                    Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: const BoxDecoration(
                                        color: Color(0xFF10B981), // Premium emerald green check
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.check_rounded,
                                        color: Colors.white,
                                        size: 14,
                                      ),
                                    )
                                  else if (!isEnabled)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF3F3F3),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: const Text(
                                        'Soon',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF8F8F8F),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

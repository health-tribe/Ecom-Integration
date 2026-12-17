import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:health_tribe_app/core/services/api_service.dart';
import 'package:health_tribe_app/core/theme/app_theme.dart';

class DocumentListWidget extends StatelessWidget {
  final List<dynamic> documents;
  final VoidCallback onRefresh;
  final VoidCallback? onUpload;
  final VoidCallback? onLens;

  const DocumentListWidget({
    super.key,
    required this.documents,
    required this.onRefresh,
    this.onUpload,
    this.onLens,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        // Header Strip
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            children: [
              const Icon(Icons.description_outlined, color: Color(0xFF2D9561), size: 18),
              const SizedBox(width: 8),
              const Text('Documents', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const Spacer(),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: onLens,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: Lottie.asset(
                      'shutter-lens.json',
                      width: 28,
                      height: 28,
                      fit: BoxFit.contain,
                    ),
                    tooltip: 'Scan Document',
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: onUpload,
                      icon: const Icon(Icons.upload_file_outlined, size: 16),
                      label: const Text('Upload', style: TextStyle(fontSize: 13)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        elevation: 0,
                        side: BorderSide(color: Colors.grey[200]!),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        // Filter Chips (Scrollable)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              _FilterChip(label: 'All Categories', icon: Icons.filter_list),
              const SizedBox(width: 10),
              _FilterChip(label: 'Upload: Recent first', icon: Icons.calendar_today_outlined),
            ],
          ),
        ),
        // List
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async => onRefresh(),
            child: documents.isEmpty
                ? _buildEmptyState()
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: documents.length,
                    itemBuilder: (_, i) {
                      final doc = documents[i];
                      return _DocumentCard(
                        doc: doc,
                        isDark: isDark,
                        onRefresh: onRefresh,
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.folder_open_outlined, size: 60, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Text('No documents uploaded', style: TextStyle(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final IconData icon;
  const _FilterChip({required this.label, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.grey[600]),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 13, color: Colors.grey[700])),
          const SizedBox(width: 4),
          const Icon(Icons.keyboard_arrow_down, size: 16, color: Colors.grey),
        ],
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  final dynamic doc;
  final bool isDark;
  final VoidCallback onRefresh;

  const _DocumentCard({required this.doc, required this.isDark, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    final type = (doc['file_type'] ?? 'other').toString().toLowerCase();
    final isLab = type == 'lab_report' || type == 'pathology';
    
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: Row(
        children: [
          // Icon Box (Blue or Red)
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: isLab ? const Color(0xFFEAF2FF) : const Color(0xFFFFEAEA),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              isLab ? Icons.image_outlined : Icons.description_outlined,
              color: isLab ? const Color(0xFF4A90E2) : const Color(0xFFE65C2B),
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          // Details
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        doc['title'] ?? 'Report...',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 4),
                    _TypeBadge(label: isLab ? 'Pathology' : 'Other', isLab: isLab),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.calendar_today, size: 12, color: Color(0xFF4A90E2)),
                    const SizedBox(width: 4),
                    Text(
                      'Jan 7, 2026', // Mock date for UI match
                      style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '• Uploaded Mar 18',
                      style: TextStyle(fontSize: 11, color: Colors.grey[400]),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    // AI Parse Button
                    GestureDetector(
                      onTap: () async {
                        try {
                          final parseRes = await ApiService.authPost('api/health/parse-lab-report', body: {'document_ids': [doc['id']]});
                          if (!parseRes.success) throw Exception(parseRes.error ?? 'AI Parsing failed');
                          
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('AI Parse initiated successfully!'))
                            );
                          }
                          onRefresh();
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Error: ${e.toString()}'), backgroundColor: Colors.red)
                            );
                          }
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.grey[50],
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.grey[200]!),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.auto_awesome, size: 12, color: Colors.black),
                            const SizedBox(width: 4),
                            const Text('AI Parse', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text('View', style: TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(width: 16),
                    GestureDetector(
                      onTap: () async {
                        await ApiService.authDelete('api/health/documents/${doc['id']}');
                        onRefresh();
                      },
                      child: const Icon(Icons.delete_outline, color: Color(0xFFE65C2B), size: 18),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final String label;
  final bool isLab;
  const _TypeBadge({required this.label, required this.isLab});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(isLab ? Icons.science_outlined : Icons.description_outlined, size: 10, color: Colors.grey[600]),
          const SizedBox(width: 2),
          Text(label, style: TextStyle(fontSize: 9, color: Colors.grey[600], fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}


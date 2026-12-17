import 'package:flutter/material.dart';

class PostCard extends StatelessWidget {
  const PostCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text("User Name", style: TextStyle(fontWeight: FontWeight.bold)),
                    Text("2 hours ago", style: TextStyle(color: Colors.grey, fontSize: 12)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Text("This is a placeholder for a post. Users will share updates, achievements, or ask questions in the community."),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton.icon(onPressed: () {}, icon: const Icon(Icons.thumb_up_alt_outlined), label: const Text("Like")),
                TextButton.icon(onPressed: () {}, icon: const Icon(Icons.comment_outlined), label: const Text("Comment")),
                TextButton.icon(onPressed: () {}, icon: const Icon(Icons.share_outlined), label: const Text("Share")),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

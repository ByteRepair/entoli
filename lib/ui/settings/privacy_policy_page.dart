import "package:flutter/material.dart";
import "package:entoli_core/view/chat/widgets/markdown_text.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../core/l10n/phrases.dart";
import "../../data/privacy_policy_data.dart";

class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PageBar(title: context.tr(SettingsPhrase.privacyPolicy)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [const MarkdownText(bundledPrivacyPolicy)],
      ),
    );
  }
}

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../design/design.dart';
import '../models.dart';
import '../services/api_client.dart';
import '../state/chat_store.dart';

/// Lists a group's webhooks and lets its owner add or delete them.
class WebhooksSection extends StatefulWidget {
  const WebhooksSection({super.key, required this.conversationId});
  final String conversationId;

  @override
  State<WebhooksSection> createState() => _WebhooksSectionState();
}

class _WebhooksSectionState extends State<WebhooksSection> {
  late final ApiClient _api = context.read<ChatStore>().api;
  List<Webhook>? _hooks;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final hooks = await _api.webhooks(widget.conversationId);
      if (mounted) {
        setState(() {
          _hooks = hooks;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _create() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false, // the URL is only shown once; don't lose it to a stray tap
      builder: (_) => _CreateWebhookDialog(api: _api, conversationId: widget.conversationId),
    );
    await _load();
  }

  Future<void> _delete(Webhook h) async {
    final ok = await showDevConfirm(
      context,
      title: 'delete webhook',
      message: 'ลบ ${h.name}? URL เดิมจะส่งข้อความเข้าห้องไม่ได้ทันที ข้อความเก่ายังอยู่',
      confirm: 'delete',
    );
    if (!ok) return;
    try {
      await _api.deleteWebhook(widget.conversationId, h.id);
    } on ApiException catch (e) {
      // 404: already deleted on another device, so just refresh the list.
      if (e.statusCode != 404) {
        if (mounted) setState(() => _error = e.message);
        return;
      }
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final hooks = _hooks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CommentLabel('webhooks', trailing: hooks == null ? null : '(${hooks.length})'),
        const SizedBox(height: Space.sm),
        Text(
          'ให้ CI, server หรือ script ส่งข้อความเข้าห้องนี้ด้วย curl',
          style: TextStyle(fontSize: TypeScale.small, color: c.muted, height: 1.5),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Text('error: $_error', style: TextStyle(color: c.danger)),
          )
        else if (hooks == null)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: BrailleSpinner(color: c.accent),
          ),
        for (final h in hooks ?? const <Webhook>[])
          Row(
            key: ValueKey(h.id),
            children: [
              Expanded(
                child: Text(
                  h.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: TypeScale.body,
                    fontWeight: FontWeight.w700,
                    color: context.handleColor(h.id),
                  ),
                ),
              ),
              DevButton(kind: DevButtonKind.danger, label: 'delete', onPressed: () => _delete(h)),
            ],
          ),
        const SizedBox(height: Space.xs),
        DevButton(kind: DevButtonKind.ghost, label: 'new webhook', onPressed: _create),
      ],
    );
  }
}

class _CreateWebhookDialog extends StatefulWidget {
  const _CreateWebhookDialog({required this.api, required this.conversationId});
  final ApiClient api;
  final String conversationId;

  @override
  State<_CreateWebhookDialog> createState() => _CreateWebhookDialogState();
}

class _CreateWebhookDialogState extends State<_CreateWebhookDialog> {
  final _name = TextEditingController();
  String? _error, _url;
  bool _busy = false, _copied = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'ตั้งชื่อก่อน');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final h = await widget.api.createWebhook(widget.conversationId, name);
      if (mounted) setState(() => _url = '$apiBaseUrl${h.path}');
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.dev;
    final url = _url;
    final command = 'curl -d "hello from curl" $url';
    // Back must not lose a URL that is shown only once; the buttons still close the dialog.
    return PopScope(
      canPop: !_busy && url == null,
      child: Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.all(Space.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: DevWindow(
            title: 'new webhook',
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (url == null)
                    DevField(
                      controller: _name,
                      label: '--name',
                      hint: 'เช่น GitHub CI',
                      autofocus: true,
                      maxLength: 40,
                      error: _error,
                      onSubmitted: (_) => _create(),
                    )
                  else ...[
                    Text(
                      'คัดลอกเก็บไว้ตอนนี้ URL นี้จะไม่แสดงอีก และใครมีก็ส่งข้อความเข้าห้องได้',
                      style: TextStyle(fontSize: TypeScale.small, color: c.string, height: 1.5),
                    ),
                    const SizedBox(height: Space.md),
                    Container(
                      padding: const EdgeInsets.all(Space.md),
                      decoration: BoxDecoration(
                        color: c.panel,
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: c.line),
                      ),
                      child: SelectableText(
                        command,
                        style: TextStyle(fontSize: TypeScale.small, color: c.text, height: 1.5),
                      ),
                    ),
                  ],
                  const SizedBox(height: Space.xl),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: Space.sm,
                    children: url == null
                        ? [
                            DevButton(
                              kind: DevButtonKind.ghost,
                              label: 'cancel',
                              onPressed: _busy ? null : () => Navigator.pop(context),
                            ),
                            DevButton(label: 'create', loading: _busy, onPressed: _create),
                          ]
                        : [
                            DevButton(
                              kind: DevButtonKind.ghost,
                              label: 'done',
                              onPressed: () => Navigator.pop(context),
                            ),
                            DevButton(
                              label: _copied ? '✓ copied' : 'copy command',
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: command));
                                setState(() => _copied = true);
                              },
                            ),
                          ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

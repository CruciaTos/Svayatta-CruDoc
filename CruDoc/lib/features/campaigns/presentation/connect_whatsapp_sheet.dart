import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/campaigns/data/services/whatsapp_campaign_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Shows the clinic's WhatsApp Business connection status and embeds Meta's
/// coexistence onboarding flow (with an external-browser fallback).
class ConnectWhatsAppSheet extends ConsumerStatefulWidget {
  const ConnectWhatsAppSheet({super.key, required this.asDialog});

  final bool asDialog;

  static Future<void> show(BuildContext context) {
    if (usesDesktopLayout(context)) {
      return showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 720),
            child: const ConnectWhatsAppSheet(asDialog: true),
          ),
        ),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ConnectWhatsAppSheet(asDialog: false),
    );
  }

  @override
  ConsumerState<ConnectWhatsAppSheet> createState() =>
      _ConnectWhatsAppSheetState();
}

class _ConnectWhatsAppSheetState extends ConsumerState<ConnectWhatsAppSheet> {
  final CallableClient _functions = CallableClient();

  bool _busy = false;
  String? _error;
  String? _connectUrl;
  int _progress = 0;

  bool get _supportsEmbeddedWebView => !kIsWeb && !Platform.isLinux;

  Future<void> _startConnect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _functions.call('startWhatsAppConnect', {});
      final url = (res is Map ? res['url'] as String? : null)?.trim();
      if (url == null || url.isEmpty) {
        throw const CallableException('internal', 'No connect URL returned.');
      }
      if (!mounted) return;
      setState(() {
        _connectUrl = url;
        _progress = 0;
      });
      if (!_supportsEmbeddedWebView) {
        await _openExternal();
      }
    } on CallableException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message.isEmpty
              ? "Couldn't start WhatsApp setup. Try again."
              : e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openExternal() async {
    final url = _connectUrl;
    if (url == null) return;
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) {
      setState(() => _error = "Couldn't open the browser.");
    }
  }

  Future<void> _disconnect() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect WhatsApp?'),
        content: const Text(
          'CruDoc will stop sending reminders and campaigns from your number. '
          'Your WhatsApp Business app on your phone is not affected.',
        ),
        actions: [
          CruButton(
            label: 'Cancel',
            kind: CruButtonKind.secondary,
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CruButton(
            label: 'Disconnect',
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _functions.call('disconnectWhatsApp', {});
    } on CallableException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message.isEmpty
              ? "Couldn't disconnect WhatsApp. Try again."
              : e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _openPopupWindow(CreateWindowAction action) async {
    if (!mounted) return false;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (popupCtx) => Dialog(
          backgroundColor: context.cru.surface,
          insetPadding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 660),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Facebook sign-in',
                          style: CruType.row.tint(context.cru.label),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: CruIcon(
                          CruIcons.close,
                          size: 18,
                          color: context.cru.label2,
                        ),
                        onPressed: () => Navigator.of(popupCtx).pop(),
                      ),
                    ],
                  ),
                ),
                const CruSeparator(),
                Expanded(
                  child: InAppWebView(
                    windowId: action.windowId,
                    initialSettings: InAppWebViewSettings(
                      javaScriptEnabled: true,
                      domStorageEnabled: true,
                      thirdPartyCookiesEnabled: true,
                      disableContextMenu: true,
                      isInspectable: kDebugMode,
                    ),
                    onCloseWindow: (_) {
                      if (Navigator.of(popupCtx).canPop()) {
                        Navigator.of(popupCtx).pop();
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final conn = ref.watch(whatsAppConnectionProvider).value;
    final connected = conn?.canSend ?? false;

    // Close the embedded webview once Firestore confirms the connection.
    if (_connectUrl != null && connected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _connectUrl != null) {
          setState(() => _connectUrl = null);
        }
      });
    }

    final shape = RoundedSuperellipseBorder(
      borderRadius: widget.asDialog
          ? BorderRadius.circular(CruRadius.card)
          : const BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    );

    final body = Material(
      color: c.surface,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          CruSpace.s20,
          CruSpace.s20,
          CruSpace.s20,
          widget.asDialog
              ? CruSpace.s20
              : MediaQuery.viewInsetsOf(context).bottom + CruSpace.s24,
        ),
        child: Column(
          mainAxisSize: widget.asDialog ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(
              connected: connected,
              onClose: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: CruSpace.s16),
            if (_connectUrl != null) ...[
              if (_supportsEmbeddedWebView)
                _buildWebView(context, _connectUrl!)
              else
                _buildExternalWait(context),
              const SizedBox(height: CruSpace.s12),
              Row(
                children: [
                  CruLink(label: 'Open in browser', onPressed: _openExternal),
                  const Spacer(),
                  CruButton(
                    label: 'Back',
                    kind: CruButtonKind.inset,
                    onPressed: () => setState(() => _connectUrl = null),
                  ),
                ],
              ),
            ] else
              _buildStatusView(context, conn),
            if (_error != null) ...[
              const SizedBox(height: CruSpace.s12),
              Text(_error!, style: CruType.caption.tint(c.amberText)),
            ],
          ],
        ),
      ),
    );

    if (widget.asDialog) return body;
    return SafeArea(top: false, child: body);
  }

  Widget _buildWebView(BuildContext context, String url) {
    final c = context.cru;
    final web = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(CruRadius.card),
        border: Border.all(color: c.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (_progress < 100)
            LinearProgressIndicator(
              value: _progress > 0 ? _progress / 100 : null,
              minHeight: 2,
            ),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(url)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                thirdPartyCookiesEnabled: true,
                javaScriptCanOpenWindowsAutomatically: true,
                supportMultipleWindows: true,
                disableContextMenu: true,
                isInspectable: kDebugMode,
              ),
              onProgressChanged: (_, p) {
                if (mounted) setState(() => _progress = p);
              },
              onCreateWindow: (_, action) => _openPopupWindow(action),
              onReceivedError: (_, request, error) {
                if (request.isForMainFrame == true && mounted) {
                  setState(() {
                    _error =
                        "Couldn't load the WhatsApp setup page. "
                        'You can open it in your browser instead.';
                  });
                }
              },
            ),
          ),
        ],
      ),
    );

    if (widget.asDialog) return Expanded(child: web);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: web,
    );
  }

  Widget _buildExternalWait(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.all(CruSpace.s16),
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(CruRadius.card),
      ),
      child: Text(
        'Finish signing in with Facebook in your browser. '
        'This screen updates automatically once connected.',
        style: CruType.text.tint(c.label2),
      ),
    );
  }

  Widget _buildStatusView(BuildContext context, WhatsAppConnection? conn) {
    final c = context.cru;
    final connected = conn?.canSend ?? false;
    final needsReauth = conn?.needsReauth ?? false;
    final pendingRegister = conn?.status == 'pending_register';

    final (pillText, pillBg, pillFg) = connected
        ? ('Connected', c.greenTint, c.greenText)
        : needsReauth
        ? ('Reconnect needed', c.amberTint, c.amberText)
        : pendingRegister
        ? ('Setup incomplete', c.amberTint, c.amberText)
        : ('Not connected', c.inset, c.label2);

    final headline = connected
        ? (conn!.displayPhoneNumber ?? 'Connected number')
        : needsReauth
        ? 'WhatsApp session expired'
        : pendingRegister
        ? 'Coexistence scan not finished'
        : 'Send from your clinic number';

    final detail = connected
        ? (conn!.verifiedName?.isNotEmpty == true
              ? '${conn.verifiedName} · Keep using WhatsApp Business on your phone.'
              : 'Keep using WhatsApp Business on your phone.')
        : needsReauth
        ? 'Connect again with Facebook to resume reminders and campaigns.'
        : pendingRegister
        ? 'Scan the QR code with the WhatsApp Business app on your phone.'
        : 'Sign in with Facebook and scan a QR code in WhatsApp Business.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(CruSpace.s16),
          decoration: BoxDecoration(
            color: c.inset,
            borderRadius: BorderRadius.circular(CruRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CruPill(text: pillText, background: pillBg, foreground: pillFg),
              const SizedBox(height: CruSpace.s12),
              Text(headline, style: CruType.row.tint(c.label)),
              const SizedBox(height: CruSpace.s4),
              Text(detail, style: CruType.caption.tint(c.label2)),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (connected || needsReauth) ...[
              CruButton(
                label: 'Disconnect',
                kind: CruButtonKind.inset,
                onPressed: _busy ? null : _disconnect,
              ),
              if (!connected) const SizedBox(width: CruSpace.s8),
            ],
            if (!connected)
              CruButton(
                label: _busy
                    ? 'Starting…'
                    : needsReauth
                    ? 'Connect again'
                    : 'Connect WhatsApp',
                onPressed: _busy ? null : _startConnect,
              ),
          ],
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.connected, required this.onClose});

  final bool connected;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      children: [
        CruIconTile(
          icon: CruIcons.whatsapp,
          tone: connected ? CruTileTone.green : CruTileTone.amber,
        ),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: Text('WhatsApp', style: CruType.headline.tint(c.label)),
        ),
        IconButton(
          tooltip: 'Close',
          icon: CruIcon(CruIcons.close, size: 18, color: c.label2),
          onPressed: onClose,
        ),
      ],
    );
  }
}

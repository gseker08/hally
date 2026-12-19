import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/design/icons.dart';
import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';

/// The flash choices of the in-app camera, in the order the flash button steps through them.
enum CameraFlash { off, auto, on, torch }

extension CameraFlashX on CameraFlash {
  FlashMode get mode => switch (this) {
        CameraFlash.off => FlashMode.off,
        CameraFlash.auto => FlashMode.auto,
        CameraFlash.on => FlashMode.always,
        CameraFlash.torch => FlashMode.torch,
      };

  IconData get icon => switch (this) {
        CameraFlash.off => HallyIcons.lightningSlash,
        CameraFlash.auto => HallyIcons.lightningA,
        CameraFlash.on => HallyIcons.lightning,
        CameraFlash.torch => HallyIcons.flashlight,
      };

  String label(AppLocalizations l10n) => switch (this) {
        CameraFlash.off => l10n.cameraFlashOff,
        CameraFlash.auto => l10n.cameraFlashAuto,
        CameraFlash.on => l10n.cameraFlashOn,
        CameraFlash.torch => l10n.cameraFlashTorch,
      };

  CameraFlash get next => CameraFlash.values[(index + 1) % CameraFlash.values.length];
}

/// The last flash choice, kept while the app runs so the next photo starts the same way.
final cameraFlashProvider = StateProvider<CameraFlash>((ref) => CameraFlash.auto);

/// Takes a photo for reading (school notices, vault pages). Opens Hally's own camera so the flash can be chosen
/// (Kapalı / Otomatik / Açık / Fener); when the phone has no usable camera for the plugin, falls back to the
/// phone's camera app. Tests replace it.
typedef DocumentPhotoTaker = Future<XFile?> Function(BuildContext context);

final documentPhotoTakerProvider = Provider<DocumentPhotoTaker>((ref) => takeDocumentPhoto);

Future<XFile?> takeDocumentPhoto(BuildContext context) async {
  List<CameraDescription> cameras;
  try {
    cameras = await availableCameras();
  } catch (_) {
    cameras = const [];
  }
  final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? cameras.firstOrNull;
  if (back == null || !context.mounted) return _systemCamera();
  final result = await Navigator.of(context, rootNavigator: true).push<_CameraResult>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => DocumentCameraScreen(camera: back)),
  );
  if (result == null) return null;
  if (result.denied != null) throw result.denied!;
  return result.fallback ? _systemCamera() : result.file;
}

Future<XFile?> _systemCamera() => ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);

class _CameraResult {
  const _CameraResult.photo(this.file)
      : fallback = false,
        denied = null;
  const _CameraResult.fallback()
      : file = null,
        fallback = true,
        denied = null;
  const _CameraResult.denied(this.denied)
      : file = null,
        fallback = false;
  final XFile? file;
  final bool fallback;

  /// The person said no to the camera; the caller tells them where to allow it.
  final CameraException? denied;
}

/// Full-screen viewfinder: close at the top left, the flash button at the top right, a hint and the shutter below.
class DocumentCameraScreen extends ConsumerStatefulWidget {
  const DocumentCameraScreen({super.key, required this.camera});

  final CameraDescription camera;

  @override
  ConsumerState<DocumentCameraScreen> createState() => _DocumentCameraScreenState();
}

class _DocumentCameraScreenState extends ConsumerState<DocumentCameraScreen> with WidgetsBindingObserver {
  CameraController? _controller;
  bool _hasFlash = true;
  bool _busy = false;

  /// Android's permission question pauses the app; without this the return from it would start the camera a second time.
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    if (_starting) return;
    _starting = true;
    final controller = CameraController(widget.camera, ResolutionPreset.veryHigh, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
    try {
      await controller.initialize();
    } catch (e) {
      await controller.dispose();
      // Refused: the phone's camera app needs the same permission and would only ask again. Busy: let it take over.
      final denied = e is CameraException && e.code.startsWith('CameraAccess') ? e : null;
      if (mounted) Navigator.of(context).pop(denied != null ? _CameraResult.denied(denied) : const _CameraResult.fallback());
      return;
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    var hasFlash = true;
    try {
      await controller.setFlashMode(ref.read(cameraFlashProvider).mode);
    } catch (_) {
      hasFlash = false; // e.g. tablets without a flash: the button is hidden.
    }
    _starting = false;
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _controller = controller;
      _hasFlash = hasFlash;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (state == AppLifecycleState.inactive && controller != null) {
      _controller = null;
      setState(() {});
      controller.dispose();
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      _start();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _cycleFlash() async {
    final next = ref.read(cameraFlashProvider).next;
    ref.read(cameraFlashProvider.notifier).state = next;
    HapticFeedback.selectionClick();
    try {
      await _controller?.setFlashMode(next.mode);
    } catch (_) {}
  }

  Future<void> _shoot() async {
    final controller = _controller;
    if (controller == null || _busy || controller.value.isTakingPicture) return;
    setState(() => _busy = true);
    HapticFeedback.mediumImpact();
    try {
      final file = await controller.takePicture();
      // The torch stays on only while the viewfinder is open.
      if (ref.read(cameraFlashProvider) == CameraFlash.torch) await controller.setFlashMode(FlashMode.off);
      if (mounted) Navigator.of(context).pop(_CameraResult.photo(file));
    } catch (_) {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        key: const Key('camera.screen'),
        backgroundColor: HallyColors.canvasDark,
        body: Stack(fit: StackFit.expand, children: [
          if (ready)
            Center(
              child: AspectRatio(
                // The preview size is landscape; the phone is held upright.
                aspectRatio: 1 / controller.value.aspectRatio,
                child: CameraPreview(controller),
              ),
            )
          else
            const Center(child: CircularProgressIndicator(color: HallyColors.inkDark)),
          CameraOverlay(
            flash: _hasFlash ? ref.watch(cameraFlashProvider) : null,
            onClose: () => Navigator.of(context).pop(),
            onFlash: ready ? _cycleFlash : null,
            onShutter: ready && !_busy ? _shoot : null,
          ),
        ]),
      ),
    );
  }
}

/// Everything drawn over the viewfinder. [flash] is null when the camera has no flash (the button is hidden).
class CameraOverlay extends StatelessWidget {
  const CameraOverlay({super.key, required this.flash, required this.onClose, required this.onFlash, required this.onShutter});

  final CameraFlash? flash;
  final VoidCallback onClose;
  final VoidCallback? onFlash;
  final VoidCallback? onShutter;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.all(HallySpace.sm),
          child: Row(children: [
            CameraGlassButton(
              key: const Key('camera.close'),
              tooltip: l10n.cancel,
              onTap: onClose,
              child: const Icon(HallyIcons.x, color: HallyColors.inkDark, size: 24),
            ),
            const Spacer(),
            if (flash != null) CameraFlashButton(flash: flash!, onTap: onFlash),
          ]),
        ),
        const Spacer(),
        CameraHint(text: l10n.cameraHint),
        const SizedBox(height: HallySpace.md),
        CameraShutter(onTap: onShutter, label: l10n.captureCamera),
        const SizedBox(height: HallySpace.lg),
      ]),
    );
  }
}

/// Round dark-glass button over the viewfinder (≥48pt).
class CameraGlassButton extends StatelessWidget {
  const CameraGlassButton({super.key, required this.child, required this.onTap, required this.tooltip, this.wide = false});

  final Widget child;
  final VoidCallback? onTap;
  final String tooltip;
  final bool wide;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: HallyColors.canvasDark.withValues(alpha: 0.55),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: wide ? HallySpace.md : HallySpace.sm),
                child: Center(widthFactor: 1, child: child),
              ),
            ),
          ),
        ),
      );
}

/// Flash pill: icon + the current choice in words ("Flaş otomatik"); each tap moves to the next choice.
class CameraFlashButton extends StatelessWidget {
  const CameraFlashButton({super.key, required this.flash, required this.onTap});

  final CameraFlash flash;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lit = flash == CameraFlash.on || flash == CameraFlash.torch;
    final color = lit ? HallyColors.butterDark : HallyColors.inkDark;
    return Semantics(
      button: true,
      label: flash.label(l10n),
      hint: l10n.cameraFlashChange,
      excludeSemantics: true,
      child: CameraGlassButton(
        key: const Key('camera.flash'),
        tooltip: l10n.cameraFlashChange,
        onTap: onTap,
        wide: true,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(flash.icon, key: Key('camera.flash.${flash.name}'), color: color, size: 22),
          const SizedBox(width: HallySpace.xs + 2),
          Text(flash.label(l10n), style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 14)),
        ]),
      ),
    );
  }
}

class CameraHint extends StatelessWidget {
  const CameraHint({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm),
        decoration: BoxDecoration(color: HallyColors.canvasDark.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(HallyRadius.pill)),
        child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: HallyColors.inkDark, fontSize: 14)),
      );
}

/// The big round shutter.
class CameraShutter extends StatelessWidget {
  const CameraShutter({super.key, required this.onTap, required this.label});

  final VoidCallback? onTap;
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          key: const Key('camera.shutter'),
          onTap: onTap,
          child: Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: HallyColors.inkDark, width: 4)),
            padding: const EdgeInsets.all(5),
            child: DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, color: HallyColors.inkDark.withValues(alpha: onTap == null ? 0.4 : 1)),
            ),
          ),
        ),
      );
}

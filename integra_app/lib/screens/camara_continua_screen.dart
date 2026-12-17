// ============================================================
// Integra Del Centro, S.C.
// Desarrollado por: HIRAM JAFET VELAZQUEZ SANTANDER
// screens/camara_continua_screen.dart v1.0
// Descripción: Cámara integrada de disparo continuo sin pantalla
//   de confirmación ("palomita"). Permite capturar decenas de fotos
//   seguidas con un solo toque, cambiar tipo (Mercancia / Averia /
//   Documento), controlar flash/linterna, zoom, enfoque táctil y
//   deshacer la última captura.
// ============================================================

import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';

import '../services/foto_storage_service.dart';
import '../utils/image_helper.dart';

class FotoCapturadaResult {
  final String id;
  File file;
  final String tipo;
  final String descripcion;
  bool guardada;
  bool cancelada;

  FotoCapturadaResult({
    required this.id,
    required this.file,
    required this.tipo,
    required this.descripcion,
    this.guardada = false,
    this.cancelada = false,
  });
}

class CamaraContinuaScreen extends StatefulWidget {
  final String destinoNombre;
  final String tipoInicial;
  final String descripcionInicial;
  final void Function(File file, String tipo, String descripcion)?
      onFotoGuardada;
  final void Function(String ruta)? onFotoEliminada;
  final void Function(String ruta, String tipoDetectado)? onTipoDetectado;

  const CamaraContinuaScreen({
    super.key,
    required this.destinoNombre,
    this.tipoInicial = 'Mercancia',
    this.descripcionInicial = '',
    this.onFotoGuardada,
    this.onFotoEliminada,
    this.onTipoDetectado,
  });

  @override
  State<CamaraContinuaScreen> createState() => _CamaraContinuaScreenState();
}

class _CamaraContinuaScreenState extends State<CamaraContinuaScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = [];
  int _camaraIndex = 0;

  bool _inicializando = true;
  String? _errorCamara;
  bool _disparando = false;
  bool _mostrarFlashCaptura = false;
  bool _cerrando = false;

  late String _tipo;
  late String _descripcion;

  FlashMode _flashMode = FlashMode.off;
  double _minZoom = 1.0;
  double _maxZoom = 4.0;
  double _zoomActual = 1.0;
  double _zoomBasePellizco = 1.0;

  Offset? _puntoEnfoqueUi;
  Timer? _enfoqueTimer;

  final List<FotoCapturadaResult> _capturas = [];
  Future<void> _colaGuardado = Future.value();
  int _pendientesGuardar = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tipo = widget.tipoInicial;
    _descripcion = widget.descripcionInicial;
    _iniciarCamara();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _enfoqueTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final CameraController? camCtrl = _controller;
    if (camCtrl == null || !camCtrl.value.isInitialized) {
      if (state == AppLifecycleState.resumed && !_cerrando) {
        _iniciarCamara();
      }
      return;
    }

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _controller = null;
      camCtrl.dispose();
    } else if (state == AppLifecycleState.resumed && !_cerrando) {
      _iniciarCamara();
    }
  }

  Color get _colorTipo {
    if (_tipo == 'Averia') return Colors.red.shade600;
    if (_tipo == 'Mercancia') return const Color(0xFF2596BE);
    return Colors.orange.shade700;
  }

  Future<void> _iniciarCamara() async {
    if (!mounted) return;
    setState(() {
      _inicializando = true;
      _errorCamara = null;
    });

    try {
      await FotoStorageService.obtenerDirectorioFotos();
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
      }
      if (_cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _inicializando = false;
          _errorCamara = 'No se detecto ninguna camara disponible.';
        });
        return;
      }

      if (_camaraIndex >= _cameras.length) {
        _camaraIndex = 0;
      } else {
        final backIdx = _cameras.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
        );
        if (backIdx >= 0 && _controller == null && _camaraIndex == 0) {
          _camaraIndex = backIdx;
        }
      }

      final prev = _controller;
      _controller = null;
      await prev?.dispose();

      final ctrl = CameraController(
        _cameras[_camaraIndex],
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await ctrl.initialize();
      try {
        await ctrl.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}
      try {
        await ctrl.setFlashMode(_flashMode);
      } catch (_) {
        _flashMode = FlashMode.off;
      }
      try {
        _minZoom = await ctrl.getMinZoomLevel();
        final maxZ = await ctrl.getMaxZoomLevel();
        _maxZoom = maxZ.clamp(_minZoom, 6.0);
        _zoomActual = _minZoom;
      } catch (_) {
        _minZoom = 1.0;
        _maxZoom = 4.0;
        _zoomActual = 1.0;
      }

      if (!mounted) {
        await ctrl.dispose();
        return;
      }

      setState(() {
        _controller = ctrl;
        _inicializando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _inicializando = false;
        _errorCamara = 'No se pudo abrir la camara integrada: $e';
      });
    }
  }

  Future<void> _tomarFotoInstantanea() async {
    final ctrl = _controller;
    if (ctrl == null ||
        !ctrl.value.isInitialized ||
        _disparando ||
        _cerrando ||
        ctrl.value.isTakingPicture) {
      return;
    }

    setState(() {
      _disparando = true;
      _mostrarFlashCaptura = true;
    });
    HapticFeedback.lightImpact();

    Future.delayed(const Duration(milliseconds: 85), () {
      if (mounted && _mostrarFlashCaptura) {
        setState(() => _mostrarFlashCaptura = false);
      }
    });

    try {
      final String tipoCaptura = _tipo;
      final String descCaptura = _descripcion;
      final XFile raw = await ctrl.takePicture();

      final item = FotoCapturadaResult(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        file: File(raw.path),
        tipo: tipoCaptura,
        descripcion: descCaptura,
      );

      if (mounted) {
        setState(() {
          _capturas.add(item);
          _pendientesGuardar++;
          _disparando = false;
        });
      } else {
        _disparando = false;
      }

      // Encolar compresión nativa + guardado permanente sin frenar el siguiente disparo
      _colaGuardado = _colaGuardado.then((_) => _guardarCapturaEnFondo(item));
    } catch (e) {
      if (mounted) {
        setState(() => _disparando = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('No se pudo capturar la foto: $e'),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _guardarCapturaEnFondo(FotoCapturadaResult item) async {
    try {
      if (item.cancelada) {
        try {
          if (await item.file.exists()) await item.file.delete();
        } catch (_) {}
        return;
      }

      final dir = await FotoStorageService.obtenerDirectorioFotos();
      final ts = DateTime.now().microsecondsSinceEpoch;
      final pre = item.tipo.toLowerCase();
      final destinoPath = '${dir.path}/${pre}_$ts.jpg';

      final int quality = item.tipo == 'Documento' ? 88 : 80;
      final int minSide = item.tipo == 'Documento' ? 1600 : 1280;

      File archivoFinal;
      try {
        final comprimido = await FlutterImageCompress.compressAndGetFile(
          item.file.path,
          destinoPath,
          quality: quality,
          minWidth: minSide,
          minHeight: minSide,
          autoCorrectionAngle: true,
          keepExif: false,
          format: CompressFormat.jpeg,
        );
        if (comprimido != null) {
          archivoFinal = File(comprimido.path);
          if (item.file.path != archivoFinal.path) {
            try {
              if (await item.file.exists()) await item.file.delete();
            } catch (_) {}
          }
        } else {
          archivoFinal = await FotoStorageService.guardarFotoPermanente(
            item.file,
            prefijo: pre,
          );
        }
      } catch (_) {
        archivoFinal = await FotoStorageService.guardarFotoPermanente(
          item.file,
          prefijo: pre,
        );
      }

      if (item.cancelada) {
        try {
          if (await archivoFinal.exists()) await archivoFinal.delete();
        } catch (_) {}
        return;
      }

      item.file = archivoFinal;
      item.guardada = true;

      widget.onFotoGuardada?.call(archivoFinal, item.tipo, item.descripcion);

      if (item.tipo == 'Documento' && widget.onTipoDetectado != null) {
        final ruta = archivoFinal.path;
        final cb = widget.onTipoDetectado!;
        ImageHelper.detectarTipoEnBackground(
          archivoFinal,
          onResultado: (tipoDetectado) => cb(ruta, tipoDetectado),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          if (_pendientesGuardar > 0) _pendientesGuardar--;
        });
      } else if (_pendientesGuardar > 0) {
        _pendientesGuardar--;
      }
    }
  }

  void _deshacerUltima() {
    if (_capturas.isEmpty || _cerrando) return;
    HapticFeedback.selectionClick();
    final ultima = _capturas.removeLast();
    ultima.cancelada = true;
    final ruta = ultima.file.path;
    if (ultima.guardada) {
      widget.onFotoEliminada?.call(ruta);
      File(ruta).delete().ignore();
    }
    setState(() {});
  }

  Future<void> _cambiarFlash() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;

    final siguiente = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.torch,
      FlashMode.torch => FlashMode.always,
      FlashMode.always => FlashMode.off,
    };

    try {
      await ctrl.setFlashMode(siguiente);
      if (mounted) setState(() => _flashMode = siguiente);
    } catch (_) {
      try {
        await ctrl.setFlashMode(FlashMode.off);
        if (mounted) setState(() => _flashMode = FlashMode.off);
      } catch (_) {}
    }
  }

  IconData get _iconoFlash => switch (_flashMode) {
        FlashMode.off => Icons.flash_off,
        FlashMode.auto => Icons.flash_auto,
        FlashMode.torch => Icons.highlight,
        FlashMode.always => Icons.flash_on,
      };

  String get _textoFlash => switch (_flashMode) {
        FlashMode.off => 'Apagado',
        FlashMode.auto => 'Auto',
        FlashMode.torch => 'Linterna',
        FlashMode.always => 'Flash',
      };

  Future<void> _aplicarZoom(double nuevoZoom) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final z = nuevoZoom.clamp(_minZoom, _maxZoom);
    try {
      await ctrl.setZoomLevel(z);
      if (mounted) setState(() => _zoomActual = z);
    } catch (_) {}
  }

  Future<void> _enfocarEnPunto(
    TapDownDetails details,
    BoxConstraints constraints,
  ) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;

    final offset = Offset(
      (details.localPosition.dx / constraints.maxWidth).clamp(0.0, 1.0),
      (details.localPosition.dy / constraints.maxHeight).clamp(0.0, 1.0),
    );

    setState(() => _puntoEnfoqueUi = details.localPosition);
    _enfoqueTimer?.cancel();
    _enfoqueTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _puntoEnfoqueUi = null);
    });

    try {
      await ctrl.setFocusPoint(offset);
      await ctrl.setExposurePoint(offset);
    } catch (_) {}
  }

  Future<void> _editarNotaRapida() async {
    final txtCtrl = TextEditingController(text: _descripcion);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nota para siguientes fotos'),
        content: TextField(
          controller: txtCtrl,
          autofocus: true,
          maxLines: 2,
          decoration: const InputDecoration(
            hintText: 'Ej: Tarima 3, caja abierta...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          if (_descripcion.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('Limpiar'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, txtCtrl.text.trim()),
            style: ElevatedButton.styleFrom(backgroundColor: _colorTipo),
            child: const Text('Aplicar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (res != null && mounted) {
      setState(() => _descripcion = res);
    }
  }

  Future<void> _finalizarYSalir() async {
    if (_cerrando) return;
    setState(() => _cerrando = true);

    try {
      if (_flashMode == FlashMode.torch) {
        await _controller?.setFlashMode(FlashMode.off);
      }
    } catch (_) {}

    await _colaGuardado;

    if (!mounted) return;
    final activas = _capturas.where((c) => !c.cancelada && c.guardada).toList();
    Navigator.pop(context, activas.length);
  }

  @override
  Widget build(BuildContext context) {
    final totalActivas = _capturas.length;
    final ultimaFoto = _capturas.isNotEmpty ? _capturas.last.file : null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _finalizarYSalir();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              // ── Barra superior: Cerrar, Destino, Nota y Flash ──
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                color: Colors.black,
                child: Row(
                  children: [
                    IconButton(
                      onPressed: _cerrando ? null : _finalizarYSalir,
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      tooltip: 'Regresar al previo',
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.destinoNombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            _descripcion.isEmpty
                                ? 'Disparo directo sin confirmacion'
                                : 'Nota: $_descripcion',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _descripcion.isEmpty
                                  ? Colors.white60
                                  : Colors.amber.shade300,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _cerrando ? null : _editarNotaRapida,
                      tooltip: 'Nota opcional',
                      icon: Icon(
                        _descripcion.isEmpty
                            ? Icons.sticky_note_2_outlined
                            : Icons.sticky_note_2,
                        color: _descripcion.isEmpty
                            ? Colors.white70
                            : Colors.amber.shade300,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _cerrando ? null : _cambiarFlash,
                      style: TextButton.styleFrom(
                        foregroundColor: _flashMode == FlashMode.off
                            ? Colors.white70
                            : Colors.amber,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: Icon(_iconoFlash, size: 20),
                      label: Text(
                        _textoFlash,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Visor de Cámara en vivo ──
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: _construirVisor(),
                ),
              ),

              // ── Controles inferiores: Tipo + Disparador + Listo ──
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                color: Colors.black,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Selector rápido de tipo dentro de la cámara
                    Row(
                      children: [
                        _botonTipo(
                          'Mercancia',
                          Icons.inventory_2,
                          const Color(0xFF2596BE),
                        ),
                        const SizedBox(width: 8),
                        _botonTipo(
                          'Averia',
                          Icons.warning_amber,
                          Colors.red.shade600,
                        ),
                        const SizedBox(width: 8),
                        _botonTipo(
                          'Documento',
                          Icons.description,
                          Colors.orange.shade700,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Fila principal: Miniatura/Deshacer | Disparador | Listo
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Izquierda: última captura + botón deshacer
                        SizedBox(
                          width: 108,
                          child: ultimaFoto == null
                              ? const Text(
                                  'Sin capturas',
                                  style: TextStyle(
                                    color: Colors.white38,
                                    fontSize: 12,
                                  ),
                                )
                              : Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Image.file(
                                          ultimaFoto,
                                          fit: BoxFit.cover,
                                          cacheWidth: 120,
                                          gaplessPlayback: true,
                                          errorBuilder: (_, __, ___) =>
                                              Container(
                                            color: Colors.white12,
                                            child: const Icon(
                                              Icons.image,
                                              color: Colors.white54,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      onPressed:
                                          _cerrando ? null : _deshacerUltima,
                                      tooltip: 'Borrar ultima foto',
                                      icon: const Icon(
                                        Icons.undo,
                                        color: Colors.white70,
                                        size: 22,
                                      ),
                                    ),
                                  ],
                                ),
                        ),

                        // Centro: Botón disparador de respuesta inmediata
                        GestureDetector(
                          onTap: _tomarFotoInstantanea,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 90),
                            width: _disparando ? 72 : 78,
                            height: _disparando ? 72 : 78,
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _colorTipo,
                                width: 4,
                              ),
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _disparando
                                    ? Colors.white70
                                    : Colors.white,
                              ),
                              child: Center(
                                child: Icon(
                                  Icons.camera_alt,
                                  color: _colorTipo,
                                  size: 30,
                                ),
                              ),
                            ),
                          ),
                        ),

                        // Derecha: Botón Listo con contador en vivo
                        SizedBox(
                          width: 108,
                          child: ElevatedButton(
                            onPressed: _cerrando ? null : _finalizarYSalir,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: totalActivas > 0
                                  ? Colors.green.shade600
                                  : Colors.white12,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _cerrando
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    totalActivas > 0
                                        ? 'Listo ($totalActivas)'
                                        : 'Salir',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _construirVisor() {
    if (_inicializando) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Colors.white),
            SizedBox(height: 12),
            Text(
              'Preparando camara...',
              style: TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ],
        ),
      );
    }

    if (_errorCamara != null ||
        _controller == null ||
        !_controller!.value.isInitialized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off, color: Colors.white54, size: 48),
              const SizedBox(height: 12),
              Text(
                _errorCamara ?? 'Camara no disponible',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _iniciarCamara,
                child: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    final ctrl = _controller!;

    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _enfocarEnPunto(d, constraints),
          onScaleStart: (_) => _zoomBasePellizco = _zoomActual,
          onScaleUpdate: (details) {
            if (details.scale != 1.0) {
              _aplicarZoom(_zoomBasePellizco * details.scale);
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(child: CameraPreview(ctrl)),

              // Indicador táctil de enfoque
              if (_puntoEnfoqueUi != null)
                Positioned(
                  left: _puntoEnfoqueUi!.dx - 28,
                  top: _puntoEnfoqueUi!.dy - 28,
                  child: IgnorePointer(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.amber, width: 2),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),

              // Botones rápidos de Zoom (1x / 2x)
              if (_maxZoom > 1.5)
                Positioned(
                  bottom: 12,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _chipZoom(1.0, '1x'),
                          const SizedBox(width: 6),
                          _chipZoom(2.0.clamp(_minZoom, _maxZoom), '2x'),
                          if (_maxZoom >= 3.0) ...[
                            const SizedBox(width: 6),
                            _chipZoom(3.0.clamp(_minZoom, _maxZoom), '3x'),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),

              // Indicador sutil de cola de guardado en segundo plano
              if (_pendientesGuardar > 0)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      'Guardando $_pendientesGuardar...',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),

              // Efecto visual de obturador (sin pausar la cámara)
              if (_mostrarFlashCaptura)
                IgnorePointer(
                  child: Container(
                    color: Colors.white.withValues(alpha: 0.35),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _chipZoom(double valor, String etiqueta) {
    final activo = (_zoomActual - valor).abs() < 0.25;
    return GestureDetector(
      onTap: () => _aplicarZoom(valor),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: activo ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          etiqueta,
          style: TextStyle(
            color: activo ? Colors.black : Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _botonTipo(String tipo, IconData icono, Color color) {
    final sel = _tipo == tipo;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tipo = tipo),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: sel ? color : Colors.white12,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: sel ? Colors.white : Colors.white24,
              width: sel ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icono, size: 15, color: Colors.white),
              const SizedBox(width: 5),
              Text(
                tipo,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

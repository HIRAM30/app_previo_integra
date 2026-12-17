// ============================================================
// Integra Del Centro, S.C.
// Desarrollado por: HIRAM JAFET VELAZQUEZ SANTANDER
// screens/nuevo_previo_screen.dart v7.0
// Mejoras v7.0:
//   - Fotos NO se guardan en base64 dentro de Hive (solo rutas)
//   - Autoguardado con debounce + flag dirty
//   - Compresión en isolate (no bloquea UI)
//   - detectDocumentType NO bloqueante
//   - Image.file con cacheWidth (lazy)
//   - Migración automática de previos viejos
// ============================================================

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:image_picker/image_picker.dart';

import '../utils/image_helper.dart';
import '../widgets/seccion_header.dart';
import '../services/usuario_service.dart';
import '../services/foto_storage_service.dart';
import '../services/drive_backup_service.dart';
import 'camara_continua_screen.dart';

const String _kBorradorBoxName = 'previos_borrador';
const String _kBorradorKey = 'actual';

class NuevoPrevioScreen extends StatefulWidget {
  final Map? previoEditar;
  final dynamic boxKeyEditar;
  const NuevoPrevioScreen({super.key, this.previoEditar, this.boxKeyEditar});

  @override
  State<NuevoPrevioScreen> createState() => _NuevoPrevioScreenState();
}

class _NuevoPrevioScreenState extends State<NuevoPrevioScreen>
    with WidgetsBindingObserver {
  final _referenciaCtrl = TextEditingController();
  final _clienteCtrl = TextEditingController();
  final _almacenCtrl = TextEditingController();
  final _houseCtrl = TextEditingController();
  final _observacionesCtrl = TextEditingController();

  List<String> _tiposBultoSeleccionados = [];
  final List<String> _tiposBulto = [
    'Palets de madera',
    'Carton',
    'Madera',
    'Cuñete',
    'Plastico',
    'Tambos',
    'Cajas de plastico',
    'Sacos',
    'Bidones',
    'Pacas',
    'Tarimas',
    'Contenedor completo',
    'Carga suelta',
    'Otro',
  ];

  String? _vieneConFactura;

  // Cada foto ahora solo guarda: {file, ruta, tipo, descripcion, bloqueId}
  final List<Map<String, dynamic>> _fotos = [];
  final List<Map<String, String>> _secciones = [];
  final List<Map<String, String>> _partidas = [];

  String? _destinoActivoId;
  String? _destinoActivoNombre;
  bool _isSaving = false;

  Timer? _autoguardadoTimer;
  Timer? _debounce;
  bool _dirty = false;
  bool _guardadoConExito = false;
  bool _yaRevisoBorrador = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final p = widget.previoEditar;
    if (p != null) {
      _poblarDesdeMapa(p);
    }
    _iniciarAutoguardado();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _revisarBorradorPendiente());
  }

  // ═══════════════════════════════════════════════════════════
  // POBLADO / MIGRACIÓN
  // ═══════════════════════════════════════════════════════════

  void _poblarDesdeMapa(Map p) {
    _referenciaCtrl.text = p['referencia'] ?? '';
    _clienteCtrl.text = p['cliente'] ?? '';
    _almacenCtrl.text = p['almacen'] ?? '';
    _houseCtrl.text = p['house'] ?? '';
    _observacionesCtrl.text = p['observaciones'] ?? '';
    _vieneConFactura = p['vieneConFactura'];

    _tiposBultoSeleccionados = List<String>.from(p['tiposBulto'] ?? []);
    if (_tiposBultoSeleccionados.isEmpty &&
        p['tipoBulto'] != null &&
        (p['tipoBulto'] as String).isNotEmpty) {
      _tiposBultoSeleccionados = [p['tipoBulto'] as String];
    }

    final rutas = List<String>.from(p['fotos'] ?? []);
    final tipos = List<String>.from(p['fotosTipos'] ?? []);
    final descs = List<String>.from(p['fotosDescripciones'] ?? []);
    final fotosBloques = List<String>.from(p['fotosBloques'] ?? []);
    final fotosBytesViejos = List<String>.from(p['fotosBytes'] ?? []);

    _secciones.clear();
    for (final raw in List.from(p['secciones'] ?? [])) {
      final s = Map<String, String>.from(raw as Map);
      _secciones.add({
        'id': s['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
        'nombre': s['nombre'] ?? 'Seccion',
        'informacion': s['informacion'] ?? '',
      });
    }

    _partidas.clear();
    for (final raw
        in List.from(p['partidas'] ?? p['particiones'] ?? [])) {
      final part = Map<String, String>.from(raw as Map);
      _partidas.add({
        'id': part['id'] ?? DateTime.now().microsecondsSinceEpoch.toString(),
        'nombre': part['nombre'] ?? 'Partida',
        'informacion': part['informacion'] ?? '',
      });
    }

    _fotos.clear();
    for (int i = 0; i < rutas.length; i++) {
      // Migración: si el archivo no existe pero hay bytes viejos, los escribimos
      var ruta = rutas[i];
      final file = File(ruta);
      if (!file.existsSync() &&
          i < fotosBytesViejos.length &&
          fotosBytesViejos[i].isNotEmpty) {
        try {
          final bytes = fotosBytesViejos[i].codeUnits;
          file.writeAsBytesSync(bytes);
        } catch (_) {}
      }

      if (file.existsSync()) {
        _fotos.add({
          'file': file,
          'ruta': ruta,
          'tipo': i < tipos.length ? tipos[i] : 'Mercancia',
          'descripcion': i < descs.length ? descs[i] : '',
          'bloqueId': i < fotosBloques.length ? fotosBloques[i] : '',
        });
      }
    }

    if (p['destinoActivoId'] != null) {
      _destinoActivoId = p['destinoActivoId'] as String?;
      _destinoActivoNombre = p['destinoActivoNombre'] as String?;
    } else if (_secciones.isNotEmpty) {
      _destinoActivoId = _secciones.first['id'];
      _destinoActivoNombre = '${_secciones.first['nombre']} (Seccion)';
    } else if (_partidas.isNotEmpty) {
      _destinoActivoId = _partidas.first['id'];
      _destinoActivoNombre = 'Partida 1: ${_partidas.first['nombre']}';
    }
  }

  // ═══════════════════════════════════════════════════════════
  // AUTOGUARDADO
  // ═══════════════════════════════════════════════════════════

  void _iniciarAutoguardado() {
    _autoguardadoTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_dirty) _guardarBorradorSilencioso();
    });
  }

  void _marcarDirty() {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () {
      if (_dirty) _guardarBorradorSilencioso();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _guardarBorradorSilencioso();
    }
  }

  bool _hayContenidoParaGuardar() {
    return _referenciaCtrl.text.trim().isNotEmpty ||
        _clienteCtrl.text.trim().isNotEmpty ||
        _fotos.isNotEmpty ||
        _secciones.isNotEmpty ||
        _partidas.isNotEmpty;
  }

  Map<String, dynamic> _construirDatosBorrador() {
    return {
      'referencia': _referenciaCtrl.text.trim(),
      'cliente': _clienteCtrl.text.trim(),
      'almacen': _almacenCtrl.text.trim(),
      'house': _houseCtrl.text.trim(),
      'observaciones': _observacionesCtrl.text.trim(),
      'tipoBulto': _tiposBultoSeleccionados.join(', '),
      'tiposBulto': _tiposBultoSeleccionados,
      'vieneConFactura': _vieneConFactura,
      'fotos': _fotos.map((f) => (f['ruta'] ?? (f['file'] as File).path)).toList(),
      'fotosTipos': _fotos.map((f) => f['tipo'] as String).toList(),
      'fotosDescripciones':
          _fotos.map((f) => (f['descripcion'] as String?) ?? '').toList(),
      'fotosBloques':
          _fotos.map((f) => (f['bloqueId'] as String?) ?? '').toList(),
      'secciones': _secciones,
      'partidas': _partidas,
      'destinoActivoId': _destinoActivoId,
      'destinoActivoNombre': _destinoActivoNombre,
      'boxKeyEditar': widget.boxKeyEditar,
      'guardadoEn': DateTime.now().toIso8601String(),
    };
  }

  Future<void> _guardarBorradorSilencioso() async {
    if (_guardadoConExito) return;
    if (!_hayContenidoParaGuardar()) return;
    try {
      final box = Hive.isBoxOpen(_kBorradorBoxName)
          ? Hive.box(_kBorradorBoxName)
          : await Hive.openBox(_kBorradorBoxName);
      await box.put(_kBorradorKey, _construirDatosBorrador());
      _dirty = false;
    } catch (_) {}
  }

  Future<void> _revisarBorradorPendiente() async {
    if (_yaRevisoBorrador) return;
    _yaRevisoBorrador = true;
    try {
      final box = Hive.isBoxOpen(_kBorradorBoxName)
          ? Hive.box(_kBorradorBoxName)
          : await Hive.openBox(_kBorradorBoxName);
      final raw = box.get(_kBorradorKey);
      if (raw == null || !mounted) return;
      final draft = Map<String, dynamic>.from(raw as Map);

      final referencia = (draft['referencia'] ?? '').toString();
      final cliente = (draft['cliente'] ?? '').toString();
      final fotosCount = List.from(draft['fotos'] ?? []).length;
      final tieneAlgo =
          referencia.isNotEmpty || cliente.isNotEmpty || fotosCount > 0;
      if (!tieneAlgo) {
        await box.delete(_kBorradorKey);
        return;
      }

      final detalle = [
        if (referencia.isNotEmpty) referencia,
        if (cliente.isNotEmpty) cliente,
        if (fotosCount > 0) '$fotosCount foto${fotosCount != 1 ? 's' : ''}',
      ].join(' · ');

      final continuar = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Previo sin guardar'),
          content: Text(
            'Encontramos un previo que no se guardo (por ejemplo, por una '
            'llamada o al cerrar la app sin querer)${detalle.isNotEmpty ? ':\n\n$detalle' : '.'}'
            '\n\n¿Deseas continuar donde te quedaste?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Descartar'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2596BE)),
              child:
                  const Text('Continuar', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );

      if (continuar == true) {
        setState(() => _poblarDesdeMapa(draft));
      } else {
        await box.delete(_kBorradorKey);
      }
    } catch (_) {}
  }

  Future<void> _borrarBorrador() async {
    try {
      final box = Hive.isBoxOpen(_kBorradorBoxName)
          ? Hive.box(_kBorradorBoxName)
          : await Hive.openBox(_kBorradorBoxName);
      await box.delete(_kBorradorKey);
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoguardadoTimer?.cancel();
    _debounce?.cancel();
    _guardarBorradorSilencioso();
    _referenciaCtrl.dispose();
    _clienteCtrl.dispose();
    _almacenCtrl.dispose();
    _houseCtrl.dispose();
    _observacionesCtrl.dispose();
    super.dispose();
  }

  Color _colorTipo(String tipo) {
    if (tipo == 'Averia') return Colors.red.shade700;
    if (tipo == 'Mercancia') return const Color(0xFF2596BE);
    return Colors.orange.shade700;
  }

  // ═══════════════════════════════════════════════════════════
  // DIÁLOGOS SECCIONES / PARTIDAS
  // ═══════════════════════════════════════════════════════════

  Future<Map<String, String>?> _dialogoEntidad(
      String titulo,
      String labelNombre,
      String labelInfo,
      TextEditingController nombreCtrl,
      TextEditingController infoCtrl) async {
    return showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: nombreCtrl,
              autofocus: true,
              decoration: InputDecoration(
                  labelText: labelNombre,
                  border: const OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: infoCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                  labelText: labelInfo,
                  border: const OutlineInputBorder())),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () {
              if (nombreCtrl.text.trim().isNotEmpty) {
                Navigator.pop(ctx, {
                  'nombre': nombreCtrl.text.trim(),
                  'informacion': infoCtrl.text.trim()
                });
              }
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2596BE)),
            child: const Text('Guardar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Future<void> _nuevaSeccion() async {
    final nombreCtrl = TextEditingController();
    final infoCtrl = TextEditingController();
    final result = await _dialogoEntidad('Nueva Seccion', 'Nombre de Seccion',
        'Informacion', nombreCtrl, infoCtrl);
    if (result != null) {
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      setState(() {
        _secciones.add({
          'id': id,
          'nombre': result['nombre']!,
          'informacion': result['informacion']!
        });
        _destinoActivoId = id;
        _destinoActivoNombre = '${result['nombre']} (Seccion)';
      });
      _marcarDirty();
    }
  }

  Future<void> _editarSeccion(int index) async {
    final s = _secciones[index];
    final nombreCtrl = TextEditingController(text: s['nombre']);
    final infoCtrl = TextEditingController(text: s['informacion']);
    final result = await _dialogoEntidad(
        'Editar Seccion', 'Nombre', 'Informacion', nombreCtrl, infoCtrl);
    if (result != null) {
      setState(() {
        _secciones[index]['nombre'] = result['nombre']!;
        _secciones[index]['informacion'] = result['informacion']!;
      });
      _marcarDirty();
    }
  }

  Future<void> _eliminarSeccion(int index) async {
    final s = _secciones[index];
    final id = s['id'];
    final cantFotos = _fotos.where((f) => f['bloqueId'] == id).length;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar Seccion'),
        content: Text(cantFotos > 0
            ? '¿Eliminar "${s['nombre']}"? Esta seccion tiene $cantFotos foto${cantFotos != 1 ? 's' : ''} asociada${cantFotos != 1 ? 's' : ''}, que tambien se eliminaran.'
            : '¿Eliminar la seccion "${s['nombre']}"?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child:
                const Text('Eliminar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmar == true) {
      setState(() {
        _fotos.removeWhere((f) => f['bloqueId'] == id);
        _secciones.removeAt(index);
        if (_destinoActivoId == id) {
          _destinoActivoId = null;
          _destinoActivoNombre = null;
        }
      });
      _marcarDirty();
    }
  }

  Future<void> _nuevaPartida() async {
    final nombreCtrl = TextEditingController();
    final infoCtrl = TextEditingController();
    final result = await _dialogoEntidad(
        'Nueva Partida', 'Mercancia', 'Descripcion', nombreCtrl, infoCtrl);
    if (result != null) {
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      setState(() {
        _partidas.add({
          'id': id,
          'nombre': result['nombre']!,
          'informacion': result['informacion']!
        });
        _destinoActivoId = id;
        _destinoActivoNombre = 'Partida ${_partidas.length}: ${result['nombre']}';
      });
      _marcarDirty();
    }
  }

  Future<void> _editarPartida(int index) async {
    final p = _partidas[index];
    final nombreCtrl = TextEditingController(text: p['nombre']);
    final infoCtrl = TextEditingController(text: p['informacion']);
    final result = await _dialogoEntidad(
        'Editar Partida', 'Mercancia', 'Descripcion', nombreCtrl, infoCtrl);
    if (result != null) {
      setState(() {
        _partidas[index]['nombre'] = result['nombre']!;
        _partidas[index]['informacion'] = result['informacion']!;
      });
      _marcarDirty();
    }
  }

  Future<void> _eliminarPartida(int index) async {
    final p = _partidas[index];
    final id = p['id'];
    final cantFotos = _fotos.where((f) => f['bloqueId'] == id).length;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar Partida'),
        content: Text(cantFotos > 0
            ? '¿Eliminar "Partida ${index + 1}: ${p['nombre']}"? Esta partida tiene $cantFotos foto${cantFotos != 1 ? 's' : ''} asociada${cantFotos != 1 ? 's' : ''}, que tambien se eliminaran.'
            : '¿Eliminar "Partida ${index + 1}: ${p['nombre']}"?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child:
                const Text('Eliminar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmar == true) {
      setState(() {
        _fotos.removeWhere((f) => f['bloqueId'] == id);
        _partidas.removeAt(index);
        if (_destinoActivoId == id) {
          _destinoActivoId = null;
          _destinoActivoNombre = null;
        }
      });
      _marcarDirty();
    }
  }

  // ═══════════════════════════════════════════════════════════
  // FOTOS
  // ═══════════════════════════════════════════════════════════

  /// Abre la cámara continua integrada directamente en 1 toque (sin sheet intermedio
  /// y sin pantalla de confirmación/"palomita" entre fotos).
  Future<void> _abrirCamaraDirecta({
    String tipoInicial = 'Mercancia',
    String descripcionInicial = '',
  }) async {
    if (_destinoActivoId == null) {
      _snack('Selecciona primero una Seccion o Partida');
      return;
    }
    final destinoId = _destinoActivoId!;
    final destinoNombre = _destinoActivoNombre ?? 'Partida';
    int agregadas = 0;

    await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => CamaraContinuaScreen(
          destinoNombre: destinoNombre,
          tipoInicial: tipoInicial,
          descripcionInicial: descripcionInicial,
          onFotoGuardada: (File file, String tipo, String desc) {
            agregadas++;
            // Mutamos en memoria sin reconstruir toda la pantalla oculta en cada disparo
            _fotos.add({
              'file': file,
              'ruta': file.path,
              'tipo': tipo,
              'descripcion': desc,
              'bloqueId': destinoId,
            });
            _marcarDirty();
          },
          onFotoEliminada: (String ruta) {
            final idx = _fotos.lastIndexWhere(
              (f) => (f['ruta'] ?? (f['file'] as File).path) == ruta,
            );
            if (idx >= 0) {
              _fotos.removeAt(idx);
              if (agregadas > 0) agregadas--;
              _marcarDirty();
            }
          },
          onTipoDetectado: (ruta, tipoDetectado) {
            final idx = _fotos.indexWhere(
              (f) => (f['ruta'] ?? (f['file'] as File).path) == ruta,
            );
            if (idx >= 0) {
              _fotos[idx]['tipo'] = tipoDetectado;
              _fotos[idx]['tipoAuto'] = true;
              if (mounted) setState(() {});
              _marcarDirty();
            }
          },
        ),
      ),
    );

    if (!mounted) return;
    setState(() {});
    if (agregadas > 0) {
      _snack(
        agregadas == 1
            ? 'Foto agregada a $destinoNombre'
            : '$agregadas fotos agregadas a $destinoNombre',
      );
    }
  }

  Future<void> _agregarFotos() async {
    if (_destinoActivoId == null) {
      _snack('Selecciona primero una Seccion o Partida');
      return;
    }
    final destinoId = _destinoActivoId!;
    final destinoNombre = _destinoActivoNombre ?? 'Partida';
    int fotosAgregadas = 0;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FotoContinuaSheet(
        destinoNombre: destinoNombre,
        onAbrirCamaraContinua: (String tipo, String desc) async {
          await _abrirCamaraDirecta(
            tipoInicial: tipo,
            descripcionInicial: desc,
          );
        },
        onFotoCapturada: (File file, String tipo, String desc) {
          fotosAgregadas++;
          setState(() {
            _fotos.add({
              'file': file,
              'ruta': file.path,
              'tipo': tipo,
              'descripcion': desc,
              'bloqueId': destinoId,
            });
          });
          _marcarDirty();
        },
        onFotosCapturadas: (List<File> files, String tipo, String desc) {
          fotosAgregadas += files.length;
          setState(() {
            for (final file in files) {
              _fotos.add({
                'file': file,
                'ruta': file.path,
                'tipo': tipo,
                'descripcion': desc,
                'bloqueId': destinoId,
              });
            }
          });
          _marcarDirty();
        },
        onTipoDetectado: (ruta, tipoDetectado) {
          setState(() {
            final idx = _fotos.indexWhere(
              (f) => (f['ruta'] ?? (f['file'] as File).path) == ruta,
            );
            if (idx >= 0) {
              _fotos[idx]['tipo'] = tipoDetectado;
              _fotos[idx]['tipoAuto'] = true;
            }
          });
          _marcarDirty();
        },
      ),
    );

    if (fotosAgregadas > 0 && mounted) {
      _snack(
        fotosAgregadas == 1
            ? 'Foto agregada a $destinoNombre'
            : '$fotosAgregadas fotos agregadas a $destinoNombre',
      );
    }
  }

  Future<void> _editarDescripcion(int index) async {
    final ctrl = TextEditingController(
        text: _fotos[index]['descripcion'] as String? ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Descripcion de la foto'),
        content: TextField(
            controller: ctrl,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(
                hintText: 'Ej: Caja 1, partida 338...',
                border: OutlineInputBorder())),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2596BE)),
            child: const Text('Guardar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (result != null) {
      setState(() => _fotos[index]['descripcion'] = result);
      _marcarDirty();
    }
  }

  void _removePhoto(int i) {
    setState(() => _fotos.removeAt(i));
    _marcarDirty();
  }

  // ═══════════════════════════════════════════════════════════
  // GUARDAR PREVIO
  // ═══════════════════════════════════════════════════════════

  Future<void> _savePrevio() async {
    final referencia = _referenciaCtrl.text.trim();
    final cliente = _clienteCtrl.text.trim();
    if (referencia.isEmpty) {
      _snack('Ingresa el Master o Referencia');
      return;
    }
    if (cliente.isEmpty) {
      _snack('Ingresa el nombre del cliente');
      return;
    }
    if (_fotos.isEmpty) {
      _snack('Agrega al menos una foto');
      return;
    }

    setState(() => _isSaving = true);
    try {
      final box = Hive.box('previos');
      final id = widget.boxKeyEditar as String? ??
          DateTime.now().millisecondsSinceEpoch.toString();

      final todosLosBloques = <Map<String, String>>[];
      for (final s in _secciones) {
        todosLosBloques.add({
          'id': s['id']!,
          'nombre': s['nombre']!,
          'informacion': s['informacion']!
        });
      }
      for (int i = 0; i < _partidas.length; i++) {
        final p = _partidas[i];
        todosLosBloques.add({
          'id': p['id']!,
          'nombre': 'Partida ${i + 1}: ${p['nombre']!}',
          'informacion': p['informacion']!,
        });
      }

      final data = {
        'id': id,
        'referencia': referencia,
        'cliente': cliente,
        'almacen': _almacenCtrl.text.trim(),
        'house': _houseCtrl.text.trim(),
        'fecha': DateTime.now().toIso8601String(),
        'observaciones': _observacionesCtrl.text.trim(),
        'tipoBulto': _tiposBultoSeleccionados.join(', '),
        'tiposBulto': _tiposBultoSeleccionados,
        'vieneConFactura': _vieneConFactura,
        'iniciadoPor': widget.previoEditar?['iniciadoPor'] ??
            UsuarioService.obtenerNombre() ??
            'Desconocido',
        'fotos':
            _fotos.map((f) => (f['ruta'] ?? (f['file'] as File).path)).toList(),
        'fotosTipos': _fotos.map((f) => f['tipo'] as String).toList(),
        'fotosDescripciones':
            _fotos.map((f) => (f['descripcion'] as String?) ?? '').toList(),
        'fotosBloques':
            _fotos.map((f) => (f['bloqueId'] as String?) ?? '').toList(),
        'bloques': todosLosBloques,
        'secciones': _secciones,
        'partidas': _partidas,
        'driveRespaldado': false,
        'driveFileIds': List<String>.from(
          widget.previoEditar?['driveFileIds'] ?? const <String>[],
        ),
      };

      await box.put(id, data);
      _guardadoConExito = true;
      await _borrarBorrador();
      // Disparar respaldo automático del PDF hacia la carpeta mensual en Google Drive
      unawaited(DriveBackupService.sincronizarPendientes());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(widget.previoEditar != null
              ? 'Previo actualizado'
              : 'Previo guardado'),
          backgroundColor: Colors.green,
        ));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) _snack('Error al guardar: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _snack(String msg) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(msg)));

  void _mostrarSeleccionBultos() {
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Tipos de Bulto'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: _tiposBulto.map((tipo) {
                final seleccionado = _tiposBultoSeleccionados.contains(tipo);
                return CheckboxListTile(
                  title: Text(tipo),
                  value: seleccionado,
                  activeColor: const Color(0xFF2596BE),
                  onChanged: (val) {
                    setDialogState(() {
                      if (val == true) {
                        _tiposBultoSeleccionados.add(tipo);
                      } else {
                        _tiposBultoSeleccionados.remove(tipo);
                      }
                    });
                  },
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Listo'),
            ),
          ],
        ),
      ),
    ).then((_) {
      setState(() {});
      _marcarDirty();
    });
  }

  // ═══════════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final esEdicion = widget.previoEditar != null;

    // Pre-cálculo en una sola pasada O(N) para máxima fluidez (evita O(Partidas * Fotos))
    int docCount = 0;
    int avCount = 0;
    int mercCount = 0;
    final conteoPorBloque = <String, int>{};

    for (final f in _fotos) {
      final t = f['tipo'] as String? ?? 'Mercancia';
      if (t == 'Mercancia') {
        mercCount++;
      } else if (t == 'Averia') {
        avCount++;
      } else {
        docCount++;
      }
      final bId = f['bloqueId'] as String? ?? '';
      if (bId.isNotEmpty) {
        conteoPorBloque[bId] = (conteoPorBloque[bId] ?? 0) + 1;
      }
    }

    final nombresDestino = <String, String>{};
    for (final s in _secciones) {
      final id = s['id'];
      if (id != null) {
        nombresDestino[id] = '${s['nombre']} (Seccion)';
      }
    }
    for (int i = 0; i < _partidas.length; i++) {
      final id = _partidas[i]['id'];
      if (id != null) {
        nombresDestino[id] = 'Partida ${i + 1}: ${_partidas[i]['nombre']}';
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(esEdicion ? 'Editar Previo' : 'Nuevo Previo'),
        actions: [
          TextButton(
            onPressed: _isSaving ? null : _savePrevio,
            child: const Text(
              'GUARDAR',
              style: TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
        ],
      ),
      body: CustomScrollView(
        cacheExtent: 600,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SeccionHeader(
                    titulo: 'DATOS',
                    icono: Icons.local_shipping,
                  ),
                  _campo(
                    _referenciaCtrl,
                    'Master',
                    Icons.tag,
                    hint: 'Numero de guia master o',
                    mayusc: true,
                  ),
                  _campo(
                    _houseCtrl,
                    'House',
                    Icons.numbers,
                    hint: 'Numero de la guia house',
                    mayusc: true,
                  ),
                  _campo(
                    _clienteCtrl,
                    'Cliente',
                    Icons.business,
                    hint: 'Nombre de empresa o cliente',
                  ),
                  _campo(
                    _almacenCtrl,
                    'Almacen',
                    Icons.warehouse,
                    hint: 'Nombre del almacen',
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: _mostrarSeleccionBultos,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Tipo de Bulto',
                        hintText: 'Selecciona los tipos de embalaje',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.inventory_2),
                        suffixIcon: Icon(Icons.arrow_drop_down),
                      ),
                      child: Text(
                        _tiposBultoSeleccionados.isEmpty
                            ? 'Selecciona los tipos de embalaje'
                            : _tiposBultoSeleccionados.join(', '),
                        style: TextStyle(
                          fontSize: 14,
                          color: _tiposBultoSeleccionados.isEmpty
                              ? Colors.grey
                              : Colors.black87,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 14, bottom: 14),
                    child: TextField(
                      controller: _observacionesCtrl,
                      maxLines: 3,
                      onChanged: (_) => _marcarDirty(),
                      decoration: const InputDecoration(
                        labelText: 'Observaciones',
                        hintText: 'Notas adicionales',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.notes),
                      ),
                    ),
                  ),
                  const Divider(),
                  const SizedBox(height: 26),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Viene con factura?',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: RadioListTile<String>(
                                title: const Text('Si'),
                                value: 'Si',
                                groupValue: _vieneConFactura,
                                onChanged: (val) {
                                  setState(() => _vieneConFactura = val);
                                  _marcarDirty();
                                },
                                activeColor: const Color(0xFF2596BE),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                            Expanded(
                              child: RadioListTile<String>(
                                title: const Text('No'),
                                value: 'No',
                                groupValue: _vieneConFactura,
                                onChanged: (val) {
                                  setState(() => _vieneConFactura = val);
                                  _marcarDirty();
                                },
                                activeColor: const Color(0xFF2596BE),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Icon(
                        Icons.folder_outlined,
                        color: Colors.orange,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Secciones (Guia, Factura, Bulto)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.orange,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _nuevaSeccion,
                        icon: const Icon(
                          Icons.add_circle,
                          color: Colors.orange,
                          size: 28,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_secciones.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Sin secciones',
                        style: TextStyle(color: Colors.grey),
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ..._secciones.asMap().entries.map((e) {
                      final secId = e.value['id']!;
                      final secNombre = '${e.value['nombre']} (Seccion)';
                      return _buildCard(
                        icon: Icons.folder_outlined,
                        color: Colors.orange,
                        nombre: e.value['nombre']!,
                        informacion: e.value['informacion']!,
                        cantFotos: conteoPorBloque[secId] ?? 0,
                        tipo: 'SECCION',
                        seleccionado: _destinoActivoId == secId,
                        onSeleccionar: () => setState(() {
                          _destinoActivoId = secId;
                          _destinoActivoNombre = secNombre;
                        }),
                        onCamaraRapida: () {
                          _destinoActivoId = secId;
                          _destinoActivoNombre = secNombre;
                          _abrirCamaraDirecta(tipoInicial: 'Documento');
                        },
                        onFotos: () {
                          _destinoActivoId = secId;
                          _destinoActivoNombre = secNombre;
                          _agregarFotos();
                        },
                        onEditar: () => _editarSeccion(e.key),
                        onEliminar: () => _eliminarSeccion(e.key),
                      );
                    }),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Icon(
                        Icons.inventory_2_outlined,
                        color: Colors.blue,
                        size: 22,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Partidas',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.blue,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: _nuevaPartida,
                        icon: const Icon(
                          Icons.add_circle,
                          color: Colors.blue,
                          size: 28,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_partidas.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade50,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Sin partidas',
                        style: TextStyle(color: Colors.grey),
                        textAlign: TextAlign.center,
                      ),
                    )
                  else
                    ..._partidas.asMap().entries.map((e) {
                      final partId = e.value['id']!;
                      final partNombre =
                          'Partida ${e.key + 1}: ${e.value['nombre']}';
                      return _buildCard(
                        icon: Icons.inventory_2_outlined,
                        color: Colors.blue,
                        nombre: partNombre,
                        informacion: e.value['informacion']!,
                        cantFotos: conteoPorBloque[partId] ?? 0,
                        tipo: 'PARTIDA ${e.key + 1}',
                        seleccionado: _destinoActivoId == partId,
                        onSeleccionar: () => setState(() {
                          _destinoActivoId = partId;
                          _destinoActivoNombre = partNombre;
                        }),
                        onCamaraRapida: () {
                          _destinoActivoId = partId;
                          _destinoActivoNombre = partNombre;
                          _abrirCamaraDirecta(tipoInicial: 'Mercancia');
                        },
                        onFotos: () {
                          _destinoActivoId = partId;
                          _destinoActivoNombre = partNombre;
                          _agregarFotos();
                        },
                        onEditar: () => _editarPartida(e.key),
                        onEliminar: () => _eliminarPartida(e.key),
                      );
                    }),
                  const Divider(),
                  const SizedBox(height: 12),
                  const SeccionHeader(
                    titulo: 'Fotografias',
                    icono: Icons.photo_camera,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Total: ${_fotos.length}  o  Doc: $docCount  o  Averia: $avCount  o  Merc: $mercCount',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (_destinoActivoId != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: ElevatedButton.icon(
                            icon: const Icon(
                              Icons.photo_camera,
                              color: Colors.white,
                              size: 18,
                            ),
                            label: Text(
                              'Camara continua (${_destinoActivoNombre ?? 'Destino'})',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2596BE),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: () => _abrirCamaraDirecta(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: OutlinedButton.icon(
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              color: Color(0xFF2596BE),
                              size: 18,
                            ),
                            label: const Text(
                              'Galeria / Tipo',
                              style: TextStyle(
                                color: Color(0xFF2596BE),
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(
                                color: Color(0xFF2596BE),
                                width: 1.5,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: _agregarFotos,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_fotos.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.swap_vert,
                            size: 18,
                            color: Colors.amber.shade800,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Manten presionada una foto o arrastra el icono para reordenarla',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.amber.shade900,
                                  ),
                                ),
                                Text(
                                  'Toca una foto para editar su descripcion',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.amber.shade800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
          ),

          // Lista virtualizada (SliverReorderableList) — fluida aun con 600+ fotos
          if (_fotos.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverReorderableList(
                itemCount: _fotos.length,
                onReorder: (oldIndex, newIndex) {
                  setState(() {
                    if (newIndex > oldIndex) newIndex--;
                    final item = _fotos.removeAt(oldIndex);
                    _fotos.insert(newIndex, item);
                  });
                  _marcarDirty();
                },
                itemBuilder: (context, index) {
                  final f = _fotos[index];
                  final file = f['file'] as File;
                  final tipo = f['tipo'] as String;
                  final desc = f['descripcion'] as String? ?? '';
                  final color = _colorTipo(tipo);
                  final bId = f['bloqueId'] as String? ?? '';
                  final destinoNombre = nombresDestino[bId] ?? 'Sin destino';

                  return ReorderableDelayedDragStartListener(
                    key: ObjectKey(f),
                    index: index,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: RepaintBoundary(
                        child: Material(
                          color: Colors.transparent,
                          child: Card(
                            elevation: 2,
                            margin: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(color: color, width: 2),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 100,
                                  decoration: BoxDecoration(
                                    color: color.withValues(alpha: 0.12),
                                    borderRadius: const BorderRadius.horizontal(
                                      left: Radius.circular(10),
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        '${index + 1}',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          color: color,
                                        ),
                                      ),
                                      ReorderableDragStartListener(
                                        index: index,
                                        child: Icon(
                                          Icons.drag_indicator,
                                          color: color.withValues(alpha: 0.7),
                                          size: 20,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () => _editarDescripcion(index),
                                  child: ClipRRect(
                                    child: Image.file(
                                      file,
                                      width: 90,
                                      height: 100,
                                      fit: BoxFit.cover,
                                      cacheWidth: 180,
                                      gaplessPlayback: true,
                                      filterQuality: FilterQuality.low,
                                      errorBuilder: (_, __, ___) => Container(
                                        width: 90,
                                        height: 100,
                                        color: Colors.grey.shade200,
                                        child: const Icon(
                                          Icons.broken_image,
                                          color: Colors.grey,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () => _editarDescripcion(index),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: color.withValues(
                                                alpha: 0.15,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                color: color.withValues(
                                                  alpha: 0.5,
                                                ),
                                              ),
                                            ),
                                            child: Text(
                                              tipo,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                                color: color,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            destinoNombre,
                                            style: TextStyle(
                                              fontSize: 9,
                                              color: Colors.grey.shade600,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          if (desc.isNotEmpty)
                                            Text(
                                              desc,
                                              style: const TextStyle(
                                                fontSize: 12,
                                                color: Colors.black87,
                                              ),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            )
                                          else
                                            Row(
                                              children: [
                                                Icon(
                                                  Icons.edit,
                                                  size: 12,
                                                  color: Colors.grey.shade400,
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  'Toca para agregar descripcion',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: Colors.grey.shade400,
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                ),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.red,
                                    size: 22,
                                  ),
                                  onPressed: () => _removePhoto(index),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 36),
            sliver: SliverToBoxAdapter(
              child: ElevatedButton(
                onPressed: _isSaving ? null : _savePrevio,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.save_alt, color: Colors.white, size: 24),
                    const SizedBox(width: 10),
                    Text(
                      _isSaving
                          ? 'Guardando...'
                          : esEdicion
                              ? 'Actualizar Previo'
                              : 'Guardar Previo',
                      style: const TextStyle(fontSize: 18, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required IconData icon,
    required Color color,
    required String nombre,
    required String informacion,
    required int cantFotos,
    required String tipo,
    required bool seleccionado,
    required VoidCallback onSeleccionar,
    required VoidCallback onCamaraRapida,
    required VoidCallback onFotos,
    required VoidCallback onEditar,
    required VoidCallback onEliminar,
  }) {
    return GestureDetector(
      onTap: onSeleccionar,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: seleccionado ? color.withValues(alpha: 0.08) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: seleccionado ? color : Colors.grey.shade200,
            width: seleccionado ? 2 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          nombre,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: color,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          tipo,
                          style: TextStyle(
                            fontSize: 8,
                            fontWeight: FontWeight.bold,
                            color: color,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (informacion.isNotEmpty)
                    Text(
                      informacion,
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    '$cantFotos fotos',
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                ],
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Camara continua rapida',
                  visualDensity: VisualDensity.compact,
                  onPressed: onCamaraRapida,
                  icon: Icon(Icons.photo_camera, size: 20, color: color),
                ),
                IconButton(
                  tooltip: 'Galeria y opciones',
                  visualDensity: VisualDensity.compact,
                  onPressed: onFotos,
                  icon: Icon(
                    Icons.photo_library_outlined,
                    size: 18,
                    color: color.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Editar',
                  visualDensity: VisualDensity.compact,
                  onPressed: onEditar,
                  icon: const Icon(Icons.edit, size: 16, color: Colors.grey),
                ),
                IconButton(
                  tooltip: 'Eliminar',
                  visualDensity: VisualDensity.compact,
                  onPressed: onEliminar,
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _campo(TextEditingController ctrl, String label, IconData icon,
      {String? hint, bool mayusc = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextField(
        controller: ctrl,
        textCapitalization: mayusc
            ? TextCapitalization.characters
            : TextCapitalization.words,
        onChanged: (_) => _marcarDirty(),
        decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
            prefixIcon: Icon(icon)),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
// Sheet de captura de fotos (cámara directa y galería múltiple)
// ═══════════════════════════════════════════════════════════
class _FotoContinuaSheet extends StatefulWidget {
  final String destinoNombre;
  final Future<void> Function(String tipo, String descripcion)?
      onAbrirCamaraContinua;
  final Function(File file, String tipo, String descripcion) onFotoCapturada;
  final Function(List<File> files, String tipo, String descripcion)?
      onFotosCapturadas;
  final void Function(String ruta, String tipoDetectado)? onTipoDetectado;

  const _FotoContinuaSheet({
    required this.destinoNombre,
    this.onAbrirCamaraContinua,
    required this.onFotoCapturada,
    this.onFotosCapturadas,
    this.onTipoDetectado,
  });

  @override
  State<_FotoContinuaSheet> createState() => _FotoContinuaSheetState();
}

class _FotoContinuaSheetState extends State<_FotoContinuaSheet> {
  String _tipo = 'Mercancia';
  bool _cargando = false;
  String _mensajeCarga = '';
  final _descCtrl = TextEditingController();

  @override
  void dispose() {
    _descCtrl.dispose();
    super.dispose();
  }

  Color get _color {
    if (_tipo == 'Averia') return Colors.red.shade700;
    if (_tipo == 'Mercancia') return const Color(0xFF2596BE);
    return Colors.orange.shade700;
  }

  /// Toma UNA foto con la cámara y regresa al sheet.
  /// Single-shot: cada toque del botón abre la cámara UNA vez.
  /// El sheet permanece abierto para seguir tomando fotos.
  /// El usuario cierra el sheet con "Cancelar" cuando termina la partida.
  Future<void> _tomarFotoCamara() async {
    if (_cargando) return;
    setState(() {
      _cargando = true;
      _mensajeCarga = 'Abriendo camara...';
    });

    try {
      // Pre-cargar directorio para que el guardado sea instantáneo
      await FotoStorageService.obtenerDirectorioFotos();

      final picker = ImagePicker();
      final XFile? picked = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: _tipo == 'Documento' ? 90 : 80,
        maxWidth: _tipo == 'Documento' ? 1800 : 1600,
        maxHeight: _tipo == 'Documento' ? 1800 : 1600,
      );

      // Si picked == null el usuario presionó Atrás en la cámara:
      // simplemente volvemos al sheet, NO cerramos nada.
      if (picked == null || !mounted) return;

      setState(() => _mensajeCarga = 'Guardando foto...');

      final archivoFinal = await FotoStorageService.guardarFotoPermanente(
        File(picked.path),
        prefijo: _tipo.toLowerCase(),
      );

      if (!mounted) return;

      // Entregar la foto a la partida en tiempo real
      final desc = _descCtrl.text.trim();
      widget.onFotoCapturada(archivoFinal, _tipo, desc);

      if (_tipo == 'Documento' && widget.onTipoDetectado != null) {
        final rutaParaCallback = archivoFinal.path;
        final cb = widget.onTipoDetectado!;
        ImageHelper.detectarTipoEnBackground(
          archivoFinal,
          onResultado: (tipoDetectado) => cb(rutaParaCallback, tipoDetectado),
        );
      }
      // NO llamar Navigator.pop — el sheet se queda abierto para más fotos.
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de camara: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  /// Permite seleccionar multiples imagenes de la galeria de una sola vez
  Future<void> _elegirFotosGaleria() async {
    if (_cargando) return;
    setState(() {
      _cargando = true;
      _mensajeCarga = 'Abriendo galeria...';
    });
    try {
      final picker = ImagePicker();
      final pickedList = await picker.pickMultiImage(
        imageQuality: _tipo == 'Documento' ? 92 : 82,
        maxWidth: _tipo == 'Documento' ? 1800 : 1600,
        maxHeight: _tipo == 'Documento' ? 1800 : 1600,
      );
      if (pickedList.isEmpty) {
        if (mounted) setState(() => _cargando = false);
        return;
      }

      final desc = _descCtrl.text.trim();
      final procesadas = <File>[];

      for (int i = 0; i < pickedList.length; i++) {
        if (!mounted) break;
        final original = File(pickedList[i].path);
        final permanente = await FotoStorageService.guardarFotoPermanente(
          original,
          prefijo: _tipo.toLowerCase(),
        );
        procesadas.add(permanente);

        if (_tipo == 'Documento' && widget.onTipoDetectado != null) {
          final rutaParaCallback = permanente.path;
          final cb = widget.onTipoDetectado!;
          ImageHelper.detectarTipoEnBackground(
            permanente,
            onResultado: (tipoDetectado) =>
                cb(rutaParaCallback, tipoDetectado),
          );
        }
      }

      if (widget.onFotosCapturadas != null && procesadas.isNotEmpty) {
        widget.onFotosCapturadas!(procesadas, _tipo, desc);
      } else {
        for (final f in procesadas) {
          widget.onFotoCapturada(f, _tipo, desc);
        }
      }

      if (mounted) {
        Navigator.pop(context, procesadas.length);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error al cargar fotos: $e')));
      }
    } finally {
      if (mounted && _cargando) {
        setState(() => _cargando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 36 + bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Agregar Fotos',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    if (widget.destinoNombre.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          'Destino: ${widget.destinoNombre}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _color,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, color: Colors.grey),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Align(
              alignment: Alignment.centerLeft,
              child: Text('Tipo de foto:',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey))),
          const SizedBox(height: 8),
          Row(children: [
            _chip('Mercancia', Icons.inventory_2, const Color(0xFF2596BE)),
            const SizedBox(width: 8),
            _chip('Documento', Icons.description, Colors.orange),
            const SizedBox(width: 8),
            _chip('Averia', Icons.warning_amber_rounded, Colors.red),
          ]),
          const SizedBox(height: 14),
          const Align(
              alignment: Alignment.centerLeft,
              child: Text('Descripcion (opcional):',
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey))),
          const SizedBox(height: 6),
          TextField(
            controller: _descCtrl,
            maxLines: 2,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Ej: Caja 1, partida 338...',
              hintStyle: TextStyle(fontSize: 12, color: Colors.grey.shade400),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              suffixIcon: _descCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear,
                          size: 18, color: Colors.grey),
                      onPressed: () {
                        _descCtrl.clear();
                        setState(() {});
                      })
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 18),
          if (_cargando)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(color: _color),
                      const SizedBox(width: 14),
                      Text(
                        _mensajeCarga.isNotEmpty
                            ? _mensajeCarga
                            : 'Procesando...',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w500),
                      ),
                    ]))
          else ...[
            ElevatedButton.icon(
              icon: const Icon(Icons.camera_alt, color: Colors.white),
              label: const Text(
                'Camara continua (sin confirmacion)',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _color,
                minimumSize: const Size(double.infinity, 52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: () {
                if (widget.onAbrirCamaraContinua != null) {
                  final tipo = _tipo;
                  final desc = _descCtrl.text.trim();
                  final cb = widget.onAbrirCamaraContinua!;
                  Navigator.pop(context);
                  cb(tipo, desc);
                } else {
                  _tomarFotoCamara();
                }
              },
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              child: Text(
                'Dispara fotos seguidas con un toque, sin aceptar cada toma. Al terminar presiona Listo.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.grey.shade600,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: Icon(Icons.photo_library, color: _color),
              label: Text(
                'Elegir de galeria (varias a la vez)',
                style: TextStyle(
                  color: _color,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: _color, width: 2),
                minimumSize: const Size(double.infinity, 52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _elegirFotosGaleria,
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: _tomarFotoCamara,
                  child: Text(
                    'Camara del sistema',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(
                    'Cerrar',
                    style: TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                ),
              ],
            ),
          ],
        ]),
      ),
    );
  }

  Widget _chip(String tipo, IconData icon, Color color) {
    final sel = _tipo == tipo;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tipo = tipo),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: sel ? color.withValues(alpha: 0.15) : Colors.grey.shade100,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: sel ? color : Colors.grey.shade300,
                width: sel ? 2 : 1),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: sel ? color : Colors.grey.shade500, size: 22),
            const SizedBox(height: 4),
            Text(tipo,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: sel ? color : Colors.grey.shade500)),
          ]),
        ),
      ),
    );
  }
}
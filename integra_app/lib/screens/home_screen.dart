// ============================================================
// Integra Del Centro, S.C.
// Desarrollado por: HIRAM JAFET VELAZQUEZ SANTANDER
// screens/home_screen.dart v3.2
// Mejoras:
//   - PopScope: pregunta confirmación al presionar atrás
//   - Botón Editar (ícono naranja) en cada tarjeta de previo
//   - Botón Editar en cada tarjeta de reporte
//   - [COMENTADO] Banner de Web App de oficina (aún no existe)
//   - Tooltip de reporte cambiado a "Compartir .integra"
// ============================================================

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../models/reporte.dart';
import '../services/pdf_service_reporte.dart';
import '../services/pdf_service_previo.dart';
import '../services/export_service.dart';
import '../services/export_service_previo.dart';
import '../services/drive_backup_service.dart';
import '../services/usuario_service.dart';
import 'nuevo_previo_screen.dart';
import 'previo_detalle_screen.dart';
import 'nuevo_reporte_screen.dart';
import 'detalle_reporte_screen.dart';
import '../main.dart' show kVersionApp;

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  // ── Confirmación al salir ─────────────────────────────────
  Future<bool> _confirmarSalida() async {
    final salir = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Salir de la app?'),
        content: const Text(
            'Si sales perderás cualquier información no guardada.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF003087)),
            child: const Text('Salir',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    return salir ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final salir = await _confirmarSalida();
        if (salir && context.mounted) exit(0);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Integra Del Centro'),
          automaticallyImplyLeading: false,
          actions: [
            ValueListenableBuilder<DriveSyncState>(
              valueListenable: DriveBackupService.estado,
              builder: (ctx, st, _) {
                if (st.sincronizando) {
                  return IconButton(
                    tooltip: st.mensaje,
                    onPressed: () => _mostrarPanelDrive(context),
                    icon: const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    ),
                  );
                }
                final IconData icono;
                final Color colorIcono;
                if (!st.conectado) {
                  icono = Icons.cloud_off;
                  colorIcono = Colors.white70;
                } else if (st.pendientes > 0) {
                  icono = Icons.cloud_upload;
                  colorIcono = Colors.amber.shade200;
                } else {
                  icono = Icons.cloud_done;
                  colorIcono = Colors.greenAccent.shade200;
                }
                return IconButton(
                  tooltip: 'Respaldo en Google Drive',
                  icon: Icon(icono, color: colorIcono),
                  onPressed: () => _mostrarPanelDrive(context),
                );
              },
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            indicatorColor: Colors.white,
            labelColor: Colors.white,
            unselectedLabelColor: Colors.white60,
            tabs: const [
              Tab(icon: Icon(Icons.inventory_2_outlined),
                  text: 'Previos'),
              Tab(icon: Icon(Icons.fact_check_outlined),
                  text: 'Reportes'),
            ],
          ),
        ),
        body: TabBarView(
          controller: _tabController,
          children: [
            _PreviosTab(
              searchQuery: _searchQuery,
              searchCtrl: _searchCtrl,
              onSearch: (v) =>
                  setState(() => _searchQuery = v.toUpperCase()),
              onClear: () {
                _searchCtrl.clear();
                setState(() => _searchQuery = '');
              },
            ),
            _ReportesTab(
              searchQuery: _searchQuery,
              searchCtrl: _searchCtrl,
              onSearch: (v) =>
                  setState(() => _searchQuery = v.toUpperCase()),
              onClear: () {
                _searchCtrl.clear();
                setState(() => _searchQuery = '');
              },
            ),
          ],
        ),
      ),
    );
  }

  void _mostrarPanelDrive(BuildContext context) {
    DriveBackupService.actualizarContadores();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: ValueListenableBuilder<DriveSyncState>(
              valueListenable: DriveBackupService.estado,
              builder: (ctx, st, _) {
                final carpetaUsuario =
                    DriveBackupService.obtenerNombreCarpetaUsuario();
                final carpetaMesActual =
                    DriveBackupService.obtenerNombreCarpetaMes(DateTime.now());

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          st.conectado ? Icons.cloud_done : Icons.cloud_outlined,
                          color: st.conectado
                              ? Colors.green.shade700
                              : const Color(0xFF003087),
                          size: 28,
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'Respaldo Mensual en Google Drive',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(sheetCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.blue.shade50,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.blue.shade100),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.folder_shared_outlined,
                                size: 18,
                                color: Color(0xFF003087),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Ruta en Drive: $carpetaUsuario / $carpetaMesActual',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF003087),
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: () =>
                                    _editarNombreUsuario(context),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: const Text(
                                  'Editar nombre',
                                  style: TextStyle(fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Cada previo se guarda en PDF dentro de la carpeta del mes correspondiente. '
                            'Los previos locales cumplen ciclo de 1 mes (30 dias) y solo liberan espacio '
                            'despues de confirmar que su PDF ya esta respaldado en Drive.',
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _chipResumenDrive(
                            'Respaldados',
                            '${st.respaldados}',
                            Colors.green.shade700,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _chipResumenDrive(
                            'Pendientes',
                            '${st.pendientes}',
                            st.pendientes > 0
                                ? Colors.orange.shade800
                                : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      st.mensaje,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (st.error != null && st.error!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Text(
                          st.error!,
                          style: TextStyle(
                            fontSize: 11,
                            color: Colors.red.shade800,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (!st.conectado)
                      ElevatedButton.icon(
                        onPressed: st.sincronizando
                            ? null
                            : () => DriveBackupService.conectarGoogleDrive(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF003087),
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.login, color: Colors.white),
                        label: const Text(
                          'Vincular cuenta de Google Drive',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )
                    else ...[
                      ElevatedButton.icon(
                        onPressed: st.sincronizando
                            ? null
                            : () => DriveBackupService.sincronizarPendientes(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green.shade700,
                          minimumSize: const Size(double.infinity, 50),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: st.sincronizando
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(
                                Icons.cloud_upload,
                                color: Colors.white,
                              ),
                        label: Text(
                          st.sincronizando
                              ? 'Subiendo PDFs a Drive...'
                              : 'Respaldar pendientes ahora (${st.pendientes})',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: st.sincronizando
                            ? null
                            : () => DriveBackupService.desconectarGoogleDrive(),
                        child: Text(
                          'Desvincular cuenta (${st.emailConectado})',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _chipResumenDrive(String titulo, String valor, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            valor,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          Text(
            titulo,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade700),
          ),
        ],
      ),
    );
  }

  Future<void> _editarNombreUsuario(BuildContext context) async {
    final ctrl = TextEditingController(
      text: UsuarioService.obtenerNombre() ?? '',
    );
    final nuevo = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nombre para carpeta en Drive'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Nombre completo',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              if (ctrl.text.trim().length >= 3) {
                Navigator.pop(ctx, ctrl.text.trim());
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF003087),
            ),
            child: const Text('Guardar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (nuevo != null && nuevo.isNotEmpty) {
      await UsuarioService.guardarNombre(nuevo);
      if (mounted) setState(() {});
      DriveBackupService.actualizarContadores();
    }
  }

  void _mostrarAcercaDe() {
    showAboutDialog(
      context: context,
      applicationName: 'Sistema Aduanal Integral',
      applicationVersion: 'v$kVersionApp',
      applicationIcon: Container(
        width: 50, height: 50,
        decoration: BoxDecoration(
          color: const Color(0xFF003087),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.business,
            color: Colors.white, size: 28),
      ),
      children: const [
        Text('Previos Aduanales + Reportes de Discrepancia'),
        SizedBox(height: 12),
        Text('Integra Del Centro, S.C.',
            style: TextStyle(fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Text(
          'Desarrollado por:\nHIRAM JAFET VELAZQUEZ SANTANDER',
          style: TextStyle(color: Colors.grey, fontSize: 13),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════
// TAB 1 — PREVIOS
// ═══════════════════════════════════════════════════════════════
class _PreviosTab extends StatelessWidget {
  final String searchQuery;
  final TextEditingController searchCtrl;
  final Function(String) onSearch;
  final VoidCallback onClear;

  const _PreviosTab({
    required this.searchQuery,
    required this.searchCtrl,
    required this.onSearch,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Row(children: [
          Expanded(
            child: ElevatedButton(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute(
                      builder: (_) => const NuevoPrevioScreen())),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 56),
                backgroundColor: const Color(0xFF003087),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_circle_outline,
                      size: 24, color: Colors.white),
                  SizedBox(width: 10),
                  Text('Nuevo Previo',
                      style: TextStyle(
                          fontSize: 18, color: Colors.white)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: Colors.green.shade700,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _importar(context),
              child: const SizedBox(
                width: 56, height: 56,
                child: Icon(Icons.file_download_outlined, color: Colors.white),
              ),
            ),
          ),
        ]),
      ),
      _Buscador(
        ctrl: searchCtrl,
        hint: 'Buscar por referencia o House...',
        query: searchQuery,
        onChanged: onSearch,
        onClear: onClear,
      ),
      ValueListenableBuilder<DriveSyncState>(
        valueListenable: DriveBackupService.estado,
        builder: (ctx, st, _) {
          if (st.sincronizando) {
            return Container(
              width: double.infinity,
              color: Colors.blue.shade50,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      st.mensaje,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.blue.shade900,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            );
          }
          if (!st.conectado && st.pendientes > 0) {
            return Container(
              width: double.infinity,
              color: Colors.amber.shade50,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.cloud_off,
                    size: 16,
                    color: Colors.amber.shade900,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Conecta Google Drive arriba para respaldar ${st.pendientes} previo(s) en PDF',
                      style: TextStyle(
                        fontSize: 11,
                        color: Colors.amber.shade900,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => DriveBackupService.conectarGoogleDrive(),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      'Conectar',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }
          return const SizedBox.shrink();
        },
      ),
      const Divider(height: 1),
      Expanded(
        child: ValueListenableBuilder(
          valueListenable: Hive.box('previos').listenable(),
          builder: (context, Box box, _) {
            if (box.isEmpty) {
              return _EmptyState(
                icon: Icons.inbox_outlined,
                mensaje: 'No hay previos guardados',
                sub: 'Presiona "Nuevo Previo" para comenzar',
              );
            }
            final keys = box.keys.toList().reversed.toList();
            final filtrados = _filtrar(keys, box, searchQuery);
            if (filtrados.isEmpty) {
              return _SinResultados(query: searchQuery);
            }
            return ListView.builder(
              itemCount: filtrados.length,
              itemBuilder: (ctx, i) =>
                  _PrevioCard(boxKey: filtrados[i], box: box),
            );
          },
        ),
      ),
    ]);
  }

  List<dynamic> _filtrar(List keys, Box box, String q) {
    if (q.isEmpty) return keys;
    return keys.where((key) {
      final d = box.get(key) as Map;
      return (d['house']      ?? '').toString().toUpperCase().contains(q) ||
             (d['referencia'] ?? '').toString().toUpperCase().contains(q);
    }).toList();
  }

  Future<void> _importar(BuildContext context) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Colors.green),
              SizedBox(height: 12),
              Text('Importando Previo...'),
            ]),
          ),
        ),
      ),
    );
    String? nuevoId;
    try {
      nuevoId = await ExportServicePrevio.importarPrevio(context);
    } finally {
      if (context.mounted) Navigator.pop(context);
    }
    if (nuevoId != null && context.mounted) {
      unawaited(DriveBackupService.sincronizarPendientes());
      final data = Hive.box('previos').get(nuevoId) as Map;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PrevioDetalleScreen(previo: data, boxKey: nuevoId),
        ),
      );
    }
  }
}

// ═══════════════════════════════════════════════════════════════
// TAB 2 — REPORTES
// ═══════════════════════════════════════════════════════════════
class _ReportesTab extends StatelessWidget {
  final String searchQuery;
  final TextEditingController searchCtrl;
  final Function(String) onSearch;
  final VoidCallback onClear;

  const _ReportesTab({
    required this.searchQuery,
    required this.searchCtrl,
    required this.onSearch,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: ElevatedButton(
          onPressed: () => Navigator.push(context,
              MaterialPageRoute(
                  builder: (_) => const NuevoReporteScreen())),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(double.infinity, 56),
            backgroundColor: Colors.red.shade700,
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.add_circle_outline,
                  size: 24, color: Colors.white),
              SizedBox(width: 10),
              Text('Nuevo Reporte de Discrepancia',
                  style: TextStyle(
                      fontSize: 16, color: Colors.white)),
            ],
          ),
        ),
      ),

      // ═══════════════════════════════════════════════════════════
      // [COMENTADO] Banner informativo sobre la Web App de oficina.
      // Se reactivará cuando la Web App exista.
      // ═══════════════════════════════════════════════════════════
      // Container(
      //   margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      //   padding: const EdgeInsets.symmetric(
      //       horizontal: 12, vertical: 8),
      //   decoration: BoxDecoration(
      //     color: Colors.blue.shade50,
      //     borderRadius: BorderRadius.circular(8),
      //     border: Border.all(color: Colors.blue.shade200),
      //   ),
      //   child: Row(children: [
      //     Icon(Icons.computer,
      //         size: 18, color: Colors.blue.shade700),
      //     const SizedBox(width: 8),
      //     Expanded(
      //       child: Text(
      //         'Exporta el reporte como .integra para editarlo '
      //         'en la Web App de oficina.',
      //         style: TextStyle(
      //             fontSize: 12, color: Colors.blue.shade800),
      //       ),
      //     ),
      //   ]),
      // ),

      _Buscador(
        ctrl: searchCtrl,
        hint: 'Buscar por referencia o BL...',
        query: searchQuery,
        onChanged: onSearch,
        onClear: onClear,
      ),
      const Divider(height: 1),
      Expanded(
        child: ValueListenableBuilder(
          valueListenable: Hive.box('reportes').listenable(),
          builder: (context, Box box, _) {
            if (box.isEmpty) {
              return _EmptyState(
                icon: Icons.description_outlined,
                mensaje: 'No hay reportes guardados',
                sub: 'Crea uno nuevo o genera desde un Previo',
              );
            }
            final keys = box.keys.toList().reversed.toList();
            final filtrados = _filtrar(keys, box, searchQuery);
            if (filtrados.isEmpty) {
              return _SinResultados(query: searchQuery);
            }
            return ListView.builder(
              itemCount: filtrados.length,
              itemBuilder: (ctx, i) =>
                  _ReporteCard(boxKey: filtrados[i], box: box),
            );
          },
        ),
      ),
    ]);
  }

  List<dynamic> _filtrar(List keys, Box box, String q) {
    if (q.isEmpty) return keys;
    return keys.where((key) {
      final d = box.get(key) as Map;
      return (d['referencia']   ?? '').toString().toUpperCase().contains(q) ||
             (d['guiaBLMaster'] ?? '').toString().toUpperCase().contains(q) ||
             (d['importador']   ?? '').toString().toUpperCase().contains(q);
    }).toList();
  }
}

// ─────────────────────────────────────────────────────────────
// TARJETA DE PREVIO — con botón Editar
// ─────────────────────────────────────────────────────────────
class _PrevioCard extends StatelessWidget {
  final dynamic boxKey;
  final Box box;
  const _PrevioCard({required this.boxKey, required this.box});

  @override
  Widget build(BuildContext context) {
    final data  = box.get(boxKey) as Map;
    final fotos = List<String>.from(data['fotos'] ?? []);
    final tipos = List<String>.from(data['fotosTipos'] ?? []);
    final tieneAverias = tipos.contains('Averia');

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: tieneAverias
            ? BorderSide(color: Colors.red.shade300, width: 1.5)
            : BorderSide.none,
      ),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: tieneAverias
              ? Colors.red.shade700
              : const Color(0xFF003087),
          child: Icon(
            tieneAverias
                ? Icons.warning_amber_rounded
                : Icons.inventory_2_outlined,
            color: Colors.white, size: 20,
          ),
        ),
        title: Text(
          data['referencia'] ?? 'Sin referencia',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          [
            if ((data['cliente'] ?? '').isNotEmpty) data['cliente'],
            if ((data['house']   ?? '').isNotEmpty)
              'House: ${data['house']}',
            '${fotos.length} foto(s)',
            data['fecha']?.substring(0, 10) ?? '',
            data['driveRespaldado'] == true ? 'En Drive' : 'Pendiente Drive',
          ].join(' · '),
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Editar previo
            IconButton(
              icon: const Icon(Icons.edit_outlined,
                  color: Colors.orange, size: 24),
              tooltip: 'Editar previo',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NuevoPrevioScreen(
                    previoEditar:  data,
                    boxKeyEditar:  boxKey,
                  ),
                ),
              ),
            ),
            // PDF rápido
            IconButton(
              icon: const Icon(Icons.picture_as_pdf,
                  color: Colors.red, size: 24),
              tooltip: 'PDF del Previo',
              onPressed: () => _pdfPrevio(context, data),
            ),
            // Exportar .integra (compartir/continuar en otro telefono)
            IconButton(
              icon: const Icon(Icons.ios_share,
                  color: Colors.green, size: 24),
              tooltip: 'Exportar / Compartir Previo',
              onPressed: () => _exportar(context, data),
            ),
            // Ver detalle
            IconButton(
              icon: const Icon(Icons.remove_red_eye,
                  color: Color(0xFF003087), size: 24),
              tooltip: 'Ver detalle',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PrevioDetalleScreen(
                    previo:  data,
                    boxKey:  boxKey,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pdfPrevio(BuildContext context, Map data) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Color(0xFF003087)),
              SizedBox(height: 12),
              Text('Generando PDF del Previo...'),
            ]),
          ),
        ),
      ),
    );
    try {
      await PdfServicePrevio.generarYCompartir(data, context);
    } finally {
      if (context.mounted) Navigator.pop(context);
    }
  }

  Future<void> _exportar(BuildContext context, Map data) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Colors.green),
              SizedBox(height: 12),
              Text('Preparando archivo .integra...'),
            ]),
          ),
        ),
      ),
    );
    try {
      await ExportServicePrevio.exportarPrevio(data, context);
    } finally {
      if (context.mounted) Navigator.pop(context);
    }
  }
}

// ─────────────────────────────────────────────────────────────
// TARJETA DE REPORTE — con botón Editar
// ─────────────────────────────────────────────────────────────
class _ReporteCard extends StatelessWidget {
  final dynamic boxKey;
  final Box box;
  const _ReporteCard({required this.boxKey, required this.box});

  @override
  Widget build(BuildContext context) {
    final data    = box.get(boxKey) as Map;
    final reporte = ReportePrevio.fromMap(data);
    final disc    = reporte.totalDiscrepancias;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: disc > 0
            ? BorderSide(color: Colors.orange.shade400, width: 1.5)
            : BorderSide.none,
      ),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: CircleAvatar(
          backgroundColor: disc > 0
              ? Colors.orange.shade700
              : Colors.red.shade700,
          child: Icon(
            disc > 0
                ? Icons.warning_amber
                : Icons.fact_check_outlined,
            color: Colors.white, size: 20,
          ),
        ),
        title: Text(
          reporte.referencia.isNotEmpty
              ? reporte.referencia
              : 'Sin referencia',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          [
            if (reporte.importador.isNotEmpty) reporte.importador,
            '${reporte.hallazgos.length} hallazgo(s)',
            '${reporte.fotos.length} foto(s)',
            ReportePrevio.formatFecha(reporte.fechaCreacion),
          ].join(' · '),
          style: const TextStyle(fontSize: 12),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Editar reporte
            IconButton(
              icon: const Icon(Icons.edit_outlined,
                  color: Colors.orange, size: 24),
              tooltip: 'Editar reporte',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => NuevoReporteScreen(
                    reporteInicial: reporte,
                  ),
                ),
              ),
            ),
            // PDF oficial
            IconButton(
              icon: const Icon(Icons.picture_as_pdf,
                  color: Colors.red, size: 24),
              tooltip: 'PDF Oficial',
              onPressed: () => _pdfReporte(context, reporte),
            ),
            // Exportar .integra (compartir/respaldar)
            IconButton(
              icon: const Icon(Icons.upload_file,
                  color: Colors.green, size: 24),
              tooltip: 'Compartir .integra',
              onPressed: () => _exportar(context, reporte),
            ),
            // Ver detalle
            IconButton(
              icon: const Icon(Icons.remove_red_eye,
                  color: Color(0xFF003087), size: 24),
              tooltip: 'Ver detalle',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => DetalleReporteScreen(
                    reporteData: data,
                    boxKey:      boxKey,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pdfReporte(
      BuildContext context, ReportePrevio reporte) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Color(0xFF003087)),
              SizedBox(height: 12),
              Text('Generando PDF oficial...'),
            ]),
          ),
        ),
      ),
    );
    try {
      await PdfServiceReporte.generarYCompartir(reporte, context);
    } finally {
      if (context.mounted) Navigator.pop(context);
    }
  }

  Future<void> _exportar(
      BuildContext context, ReportePrevio reporte) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Colors.green),
              SizedBox(height: 12),
              Text('Preparando archivo .integra...'),
            ]),
          ),
        ),
      ),
    );
    try {
      await ExportService.exportarReporte(reporte, context);
    } finally {
      if (context.mounted) Navigator.pop(context);
    }
  }
}

// ─────────────────────────────────────────────────────────────
// WIDGETS AUXILIARES
// ─────────────────────────────────────────────────────────────

class _Buscador extends StatelessWidget {
  final TextEditingController ctrl;
  final String hint;
  final String query;
  final Function(String) onChanged;
  final VoidCallback onClear;

  const _Buscador({
    required this.ctrl,
    required this.hint,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        controller: ctrl,
        textCapitalization: TextCapitalization.characters,
        onChanged: (v) => onChanged(v.trim().toUpperCase()),
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon:
              const Icon(Icons.search, color: Color(0xFF003087)),
          suffixIcon: query.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close, color: Colors.grey),
                  onPressed: onClear,
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(
              vertical: 10, horizontal: 12),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String mensaje;
  final String sub;
  const _EmptyState(
      {required this.icon,
      required this.mensaje,
      required this.sub});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 64, color: Colors.grey.shade400),
          const SizedBox(height: 16),
          Text(mensaje,
              style: TextStyle(
                  fontSize: 16, color: Colors.grey.shade600)),
          const SizedBox(height: 4),
          Text(sub,
              style: TextStyle(
                  fontSize: 13, color: Colors.grey.shade500)),
        ],
      ),
    );
  }
}

class _SinResultados extends StatelessWidget {
  final String query;
  const _SinResultados({required this.query});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.search_off,
              size: 56, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          Text('Sin resultados para "$query"',
              style: TextStyle(
                  fontSize: 15, color: Colors.grey.shade500)),
        ],
      ),
    );
  }
}
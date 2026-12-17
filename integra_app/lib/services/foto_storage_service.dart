// ============================================================
// Integra Del Centro, S.C.
// Desarrollado por: HIRAM JAFET VELAZQUEZ SANTANDER
// services/foto_storage_service.dart v1.3
// Descripción: Servicio centralizado para almacenamiento persistente
//   de fotos de previos y depuración automática con ciclo de
//   retención de 1 mes (30 días). Antes de liberar espacio local,
//   verifica que el previo ya esté respaldado en PDF en Google Drive.
// ============================================================

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import 'drive_backup_service.dart';

class FotoStorageService {
  /// Período de retención de previos e imágenes en el dispositivo: 1 mes (30 días).
  static const int diasRetencion = 30;

  static const String _subCarpetaFotos = 'previos_fotos';
  static Directory? _cachedFotosDir;

  /// Obtiene o crea el directorio permanente para fotos de previos.
  /// Mantiene en memoria la referencia al directorio para evitar sobrecosto de I/O.
  static Future<Directory> obtenerDirectorioFotos() async {
    if (_cachedFotosDir != null) {
      return _cachedFotosDir!;
    }

    Directory baseDir;
    try {
      baseDir = await getApplicationDocumentsDirectory();
    } catch (_) {
      try {
        baseDir = await getTemporaryDirectory();
      } catch (__) {
        baseDir = Directory.systemTemp;
      }
    }

    final fotosDir = Directory('${baseDir.path}/$_subCarpetaFotos');
    if (!await fotosDir.exists()) {
      await fotosDir.create(recursive: true);
    }
    _cachedFotosDir = fotosDir;
    return fotosDir;
  }

  /// Guarda una foto de forma permanente en el directorio de previos.
  /// Utiliza rename como vía rápida instantánea (sub-milisegundo) con fallback a copy.
  static Future<File> guardarFotoPermanente(
    File archivoOriginal, {
    String? prefijo,
  }) async {
    try {
      final dir = await obtenerDirectorioFotos();
      final partes = archivoOriginal.path.split('.');
      final ext = partes.length > 1 ? partes.last.toLowerCase() : 'jpg';
      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final pre = prefijo != null ? '${prefijo}_' : 'foto_';
      final destinoPath = '${dir.path}/$pre$timestamp.$ext';

      if (archivoOriginal.path == destinoPath) {
        return archivoOriginal;
      }

      try {
        return await archivoOriginal.rename(destinoPath);
      } catch (_) {
        final copiado = await archivoOriginal.copy(destinoPath);
        try {
          if (await archivoOriginal.exists()) {
            await archivoOriginal.delete();
          }
        } catch (_) {}
        return copiado;
      }
    } catch (e) {
      debugPrint('[FotoStorageService] Error al guardar foto permanente: $e');
      return archivoOriginal;
    }
  }

  /// Ejecuta el respaldo pendiente hacia Google Drive y después libera espacio
  /// únicamente de aquellos previos con más de 1 mes (30 días) que ya estén
  /// confirmados en Google Drive (o que ya no tengan archivos de foto válidos).
  static Future<void> depurarFotosAntiguas({
    bool sincronizarDriveAntes = true,
    bool exigirRespaldoDrive = true,
  }) async {
    try {
      if (!Hive.isBoxOpen('previos')) return;

      // 1. Intentar subir primero cualquier previo pendiente a Google Drive
      if (sincronizarDriveAntes) {
        try {
          await DriveBackupService.sincronizarPendientes();
        } catch (e) {
          debugPrint('[FotoStorageService] Aviso sync previo a depuración: $e');
        }
      }

      final ahora = DateTime.now();
      final limiteRetencion =
          ahora.subtract(const Duration(days: diasRetencion));

      final box = Hive.box('previos');

      final rutasEnUsoProtegidas = <String>{};
      final rutasDepurables = <String>{};
      final keysPreviosVencidos = <dynamic>[];
      int retenidosPorFaltaDeRespaldo = 0;

      for (final key in box.keys) {
        final raw = box.get(key);
        if (raw is! Map) continue;

        final fechaStr = raw['fecha'] as String?;
        DateTime? fechaPrevio;
        if (fechaStr != null) {
          fechaPrevio = DateTime.tryParse(fechaStr);
        }

        final fotos = List<String>.from(raw['fotos'] ?? []);
        final vencido =
            fechaPrevio != null && fechaPrevio.isBefore(limiteRetencion);

        if (!vencido) {
          // Menos de 1 mes: conservar intacto
          rutasEnUsoProtegidas.addAll(fotos);
          continue;
        }

        // Tiene más de 1 mes (30 días): verificar si ya está respaldado en Drive
        final respaldadoEnDrive = raw['driveRespaldado'] == true;
        final tieneFotosLocales =
            DriveBackupService.tieneFotosLocalesValidas(raw);

        if (exigirRespaldoDrive && !respaldadoEnDrive && tieneFotosLocales) {
          // Aún NO está en Google Drive: NO borrar hasta que se suba su PDF
          rutasEnUsoProtegidas.addAll(fotos);
          retenidosPorFaltaDeRespaldo++;
        } else {
          // Ya respaldado en Drive (o sin fotos locales): liberar espacio
          rutasDepurables.addAll(fotos);
          keysPreviosVencidos.add(key);
        }
      }

      // Proteger fotos que sigan en un borrador activo
      if (Hive.isBoxOpen('previos_borrador')) {
        final borradorBox = Hive.box('previos_borrador');
        for (final k in borradorBox.keys) {
          final draft = borradorBox.get(k);
          if (draft is Map) {
            rutasEnUsoProtegidas.addAll(
              List<String>.from(draft['fotos'] ?? []),
            );
          }
        }
      }

      // Proteger fotos asociadas a reportes de discrepancia guardados
      if (Hive.isBoxOpen('reportes')) {
        final reportesBox = Hive.box('reportes');
        for (final k in reportesBox.keys) {
          final rep = reportesBox.get(k);
          if (rep is Map) {
            rutasEnUsoProtegidas.addAll(List<String>.from(rep['fotos'] ?? []));
          }
        }
      }

      if (keysPreviosVencidos.isNotEmpty) {
        await box.deleteAll(keysPreviosVencidos);
      }

      rutasDepurables.removeAll(rutasEnUsoProtegidas);

      int fotosBorradas = 0;
      for (final ruta in rutasDepurables) {
        try {
          final file = File(ruta);
          if (await file.exists()) {
            await file.delete();
            fotosBorradas++;
          }
        } catch (_) {}
      }

      // Limpiar archivos huérfanos en previos_fotos con más de 1 mes
      final dir = await obtenerDirectorioFotos();
      if (await dir.exists()) {
        await for (final entidad in dir.list()) {
          if (entidad is File) {
            try {
              final modificado = await entidad.lastModified();
              if (modificado.isBefore(limiteRetencion)) {
                if (!rutasEnUsoProtegidas.contains(entidad.path)) {
                  await entidad.delete();
                  fotosBorradas++;
                }
              }
            } catch (_) {}
          }
        }
      }

      DriveBackupService.actualizarContadores();

      if (keysPreviosVencidos.isNotEmpty ||
          fotosBorradas > 0 ||
          retenidosPorFaltaDeRespaldo > 0) {
        debugPrint(
          '[FotoStorageService] Depuración (>30 días): '
          '${keysPreviosVencidos.length} previos liberados, '
          '$fotosBorradas fotos eliminadas, '
          '$retenidosPorFaltaDeRespaldo retenidos esperando respaldo en Drive.',
        );
      }
    } catch (e) {
      debugPrint('[FotoStorageService] Error durante depuración: $e');
    }
  }
}

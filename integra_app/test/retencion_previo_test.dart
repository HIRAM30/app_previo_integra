import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:previo_aduanal/services/drive_backup_service.dart';
import 'package:previo_aduanal/services/foto_storage_service.dart';
import 'package:previo_aduanal/services/pdf_service_previo.dart';
import 'package:previo_aduanal/services/usuario_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Respaldo Drive + Retencion 30 dias: carpetas por usuario/mes, PDF silencioso y bloqueo hasta respaldar',
    () async {
      expect(FotoStorageService.diasRetencion, equals(30));

      final tempDir = await Directory.systemTemp.createTemp('drive_retencion_test_');
      Hive.init('${tempDir.path}/hive');

      final boxConfig = await Hive.openBox('config');
      final boxPrevios = await Hive.openBox('previos');
      final boxReportes = await Hive.openBox('reportes');
      final boxBorrador = await Hive.openBox('previos_borrador');

      // 1. Verificar nombres de carpeta en Drive (persona registrada + mes)
      await UsuarioService.guardarNombre('Juan Perez');
      expect(DriveBackupService.obtenerNombreCarpetaUsuario(), equals('Juan Perez'));
      expect(
        DriveBackupService.obtenerNombreCarpetaMes(DateTime(2026, 12, 17)),
        equals('2026-12 Diciembre'),
      );
      expect(
        DriveBackupService.obtenerNombreCarpetaMes(DateTime(2026, 1, 5)),
        equals('2026-01 Enero'),
      );

      // 2. Verificar generación silenciosa de PDF para respaldo
      final logoBytes = File('assets/images/integra_logo.png').readAsBytesSync();
      final fotoReciente = File('${tempDir.path}/foto_20_dias.png')
        ..writeAsBytesSync(logoBytes);
      final fotoVencidaPendiente = File('${tempDir.path}/foto_35d_pendiente.png')
        ..writeAsBytesSync(logoBytes);
      final fotoVencidaRespaldada = File('${tempDir.path}/foto_35d_respaldada.png')
        ..writeAsBytesSync(logoBytes);
      final fotoEnReporte = File('${tempDir.path}/foto_en_reporte.png')
        ..writeAsBytesSync(logoBytes);

      final pdfOutDir = Directory('${tempDir.path}/out_pdfs');
      final pdfs = await PdfServicePrevio.generarArchivosPdfSilencioso(
        {
          'referencia': 'REF-DRIVE-01',
          'cliente': 'CLIENTE PRUEBA',
          'almacen': 'ALMACEN LAREDO',
          'house': 'HBL-01',
          'fecha': '2026-12-17T10:00:00.000',
          'fotos': [fotoReciente.path],
          'fotosTipos': ['Mercancia'],
          'fotosDescripciones': ['Caja principal'],
          'fotosBloques': ['p1'],
          'secciones': <Map<String, String>>[],
          'partidas': [
            {'id': 'p1', 'nombre': 'Mercancia', 'informacion': '10 cajas'},
          ],
        },
        directorioSalida: pdfOutDir,
      );
      expect(pdfs.length, equals(1));
      expect(pdfs.first.existsSync(), isTrue);
      expect(pdfs.first.lengthSync(), greaterThan(1000));

      final ahora = DateTime.now();

      // Previo de 20 días (< 30 días: debe conservarse siempre)
      await boxPrevios.put('previo_20d', {
        'id': 'previo_20d',
        'referencia': 'REF-20D',
        'fecha': ahora.subtract(const Duration(days: 20)).toIso8601String(),
        'fotos': [fotoReciente.path],
        'driveRespaldado': false,
      });

      // Previo de 35 días SIN respaldar en Drive: NO debe borrarse todavía
      await boxPrevios.put('previo_35d_sin_drive', {
        'id': 'previo_35d_sin_drive',
        'referencia': 'REF-35D-PEND',
        'fecha': ahora.subtract(const Duration(days: 35)).toIso8601String(),
        'fotos': [fotoVencidaPendiente.path],
        'driveRespaldado': false,
      });

      // Previo de 35 días YA respaldado en Drive: SÍ debe liberar espacio
      await boxPrevios.put('previo_35d_en_drive', {
        'id': 'previo_35d_en_drive',
        'referencia': 'REF-35D-OK',
        'fecha': ahora.subtract(const Duration(days: 35)).toIso8601String(),
        'fotos': [fotoVencidaRespaldada.path, fotoEnReporte.path],
        'driveRespaldado': true,
      });

      await boxReportes.put('rep_1', {
        'id': 'rep_1',
        'fotos': [fotoEnReporte.path],
      });

      await FotoStorageService.depurarFotosAntiguas(sincronizarDriveAntes: false);

      // 20 días: conservado
      expect(boxPrevios.containsKey('previo_20d'), isTrue);
      expect(fotoReciente.existsSync(), isTrue);

      // 35 días SIN Drive: protegido hasta que se suba su PDF
      expect(boxPrevios.containsKey('previo_35d_sin_drive'), isTrue);
      expect(fotoVencidaPendiente.existsSync(), isTrue);

      // 35 días CON Drive confirmado: eliminado y espacio liberado
      expect(boxPrevios.containsKey('previo_35d_en_drive'), isFalse);
      expect(fotoVencidaRespaldada.existsSync(), isFalse);
      expect(fotoEnReporte.existsSync(), isTrue);

      // Ahora simulamos que previo_35d_sin_drive terminó de subirse a Drive
      await boxPrevios.put('previo_35d_sin_drive', {
        'id': 'previo_35d_sin_drive',
        'referencia': 'REF-35D-PEND',
        'fecha': ahora.subtract(const Duration(days: 35)).toIso8601String(),
        'fotos': [fotoVencidaPendiente.path],
        'driveRespaldado': true,
      });

      await FotoStorageService.depurarFotosAntiguas(sincronizarDriveAntes: false);
      expect(boxPrevios.containsKey('previo_35d_sin_drive'), isFalse);
      expect(fotoVencidaPendiente.existsSync(), isFalse);

      await boxConfig.close();
      await boxPrevios.close();
      await boxReportes.close();
      await boxBorrador.close();
      await tempDir.delete(recursive: true);
    },
  );
}

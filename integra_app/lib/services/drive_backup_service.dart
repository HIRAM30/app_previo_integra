// ============================================================
// Integra Del Centro, S.C.
// Desarrollado por: HIRAM JAFET VELAZQUEZ SANTANDER
// services/drive_backup_service.dart v1.0
// Descripción: Respaldo automático de Previos en PDF hacia Google Drive.
//   Estructura en Drive:
//     <Nombre Persona Registrada> / <YYYY-MM NombreMes> / Previo_<REF>_<Fecha>.pdf
//   Garantiza que los previos queden respaldados en PDF antes de que
//   FotoStorageService libere el espacio local al cumplir 1 mes (30 días).
// ============================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:http/http.dart' as http;

import 'pdf_service_previo.dart';
import 'usuario_service.dart';

class DriveSyncState {
  final String? emailConectado;
  final bool sincronizando;
  final String mensaje;
  final String? error;
  final int respaldados;
  final int pendientes;

  const DriveSyncState({
    this.emailConectado,
    this.sincronizando = false,
    this.mensaje = 'Sin conectar a Google Drive',
    this.error,
    this.respaldados = 0,
    this.pendientes = 0,
  });

  bool get conectado => emailConectado != null && emailConectado!.isNotEmpty;

  DriveSyncState copyWith({
    String? emailConectado,
    bool clearEmail = false,
    bool? sincronizando,
    String? mensaje,
    String? error,
    bool clearError = false,
    int? respaldados,
    int? pendientes,
  }) {
    return DriveSyncState(
      emailConectado:
          clearEmail ? null : (emailConectado ?? this.emailConectado),
      sincronizando: sincronizando ?? this.sincronizando,
      mensaje: mensaje ?? this.mensaje,
      error: clearError ? null : (error ?? this.error),
      respaldados: respaldados ?? this.respaldados,
      pendientes: pendientes ?? this.pendientes,
    );
  }
}

class DriveBackupService {
  static const String driveFileScope =
      'https://www.googleapis.com/auth/drive.file';

  static final GoogleSignIn _googleSignIn = GoogleSignIn(
    scopes: <String>[driveFileScope],
  );

  static final ValueNotifier<DriveSyncState> estado =
      ValueNotifier<DriveSyncState>(const DriveSyncState());

  static bool _inicializado = false;
  static bool _syncEnCurso = false;

  static const List<String> _mesesEs = <String>[
    'Enero',
    'Febrero',
    'Marzo',
    'Abril',
    'Mayo',
    'Junio',
    'Julio',
    'Agosto',
    'Septiembre',
    'Octubre',
    'Noviembre',
    'Diciembre',
  ];

  /// Devuelve el nombre de la carpeta principal en Drive correspondiente
  /// a la persona registrada en la aplicación.
  static String obtenerNombreCarpetaUsuario([Map? previo]) {
    final registrado = UsuarioService.obtenerNombre();
    if (registrado != null && registrado.trim().isNotEmpty) {
      return registrado.trim();
    }
    final iniciado = previo?['iniciadoPor']?.toString().trim() ?? '';
    if (iniciado.isNotEmpty && iniciado.toLowerCase() != 'desconocido') {
      return iniciado;
    }
    return 'Previos Integra';
  }

  /// Devuelve el nombre de la subcarpeta mensual, ej: "2026-12 Diciembre".
  static String obtenerNombreCarpetaMes(DateTime fecha) {
    final mesNum = fecha.month.toString().padLeft(2, '0');
    final mesNombre = _mesesEs[(fecha.month - 1).clamp(0, 11)];
    return '${fecha.year}-$mesNum $mesNombre';
  }

  /// Extrae la fecha del previo o usa la fecha actual como respaldo.
  static DateTime obtenerFechaPrevio(Map previo) {
    final raw = previo['fecha']?.toString();
    if (raw != null && raw.isNotEmpty) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed;
    }
    return DateTime.now();
  }

  /// Verifica si un previo tiene al menos 1 archivo de foto válido en disco.
  static bool tieneFotosLocalesValidas(Map previo) {
    final rutas = List<String>.from(previo['fotos'] ?? []);
    for (final r in rutas) {
      try {
        final f = File(r);
        if (f.existsSync() && f.lengthSync() > 0) return true;
      } catch (_) {}
    }
    return false;
  }

  /// Recalcula contadores de previos respaldados vs pendientes en Hive.
  static void actualizarContadores() {
    if (!Hive.isBoxOpen('previos')) return;
    final box = Hive.box('previos');
    int ok = 0;
    int pend = 0;
    for (final k in box.keys) {
      final raw = box.get(k);
      if (raw is! Map) continue;
      if (raw['driveRespaldado'] == true) {
        ok++;
      } else if (tieneFotosLocalesValidas(raw)) {
        pend++;
      }
    }
    estado.value = estado.value.copyWith(
      respaldados: ok,
      pendientes: pend,
    );
  }

  /// Inicializa la sesión silenciosa de Google Drive al abrir la app.
  static Future<void> inicializar() async {
    actualizarContadores();
    if (!_inicializado) {
      _inicializado = true;
      _googleSignIn.onCurrentUserChanged.listen((account) {
        if (account != null) {
          estado.value = estado.value.copyWith(
            emailConectado: account.email,
            mensaje: 'Conectado: ${account.email}',
            clearError: true,
          );
        } else {
          estado.value = estado.value.copyWith(
            clearEmail: true,
            mensaje: 'Sin conectar a Google Drive',
          );
        }
        actualizarContadores();
      });
    }

    try {
      final account = await _googleSignIn.signInSilently();
      if (account != null) {
        estado.value = estado.value.copyWith(
          emailConectado: account.email,
          mensaje: 'Conectado: ${account.email}',
          clearError: true,
        );
      }
    } catch (e) {
      debugPrint('[DriveBackupService] signInSilently aviso: $e');
    }
    actualizarContadores();
  }

  /// Inicia sesión interactiva con Google para autorizar Google Drive.
  static Future<bool> conectarGoogleDrive() async {
    try {
      estado.value = estado.value.copyWith(
        sincronizando: true,
        mensaje: 'Conectando con Google Drive...',
        clearError: true,
      );

      GoogleSignInAccount? account = await _googleSignIn.signIn();
      if (account == null) {
        estado.value = estado.value.copyWith(
          sincronizando: false,
          mensaje: 'Inicio de sesion cancelado',
        );
        return false;
      }

      try {
        final concedido = await _googleSignIn.requestScopes(
          <String>[driveFileScope],
        );
        if (!concedido) {
          estado.value = estado.value.copyWith(
            sincronizando: false,
            error: 'Debes autorizar el permiso de Google Drive para respaldar los PDFs.',
            mensaje: 'Permiso de Drive pendiente',
          );
          return false;
        }
      } catch (_) {
        // En Android requestScopes suele venir ya concedido desde el constructor GoogleSignIn
      }

      estado.value = estado.value.copyWith(
        emailConectado: account.email,
        sincronizando: false,
        mensaje: 'Conectado: ${account.email}',
        clearError: true,
      );

      // Disparar sincronización inmediata de pendientes
      unawaited(sincronizarPendientes());
      return true;
    } on PlatformException catch (e) {
      String detalle = 'No se pudo iniciar sesion con Google (${e.code}).';
      final msg = '${e.message ?? ''} ${e.details ?? ''}';
      if (msg.contains('10') || msg.contains('DEVELOPER_ERROR')) {
        detalle =
            'Falta registrar la huella SHA-1 del APK (com.integra.integra_app) '
            'en Google Cloud Console -> Credenciales OAuth Android y habilitar Google Drive API.';
      }
      estado.value = estado.value.copyWith(
        sincronizando: false,
        error: detalle,
        mensaje: 'Error al conectar Drive',
      );
      return false;
    } catch (e) {
      estado.value = estado.value.copyWith(
        sincronizando: false,
        error: 'Error al conectar Google Drive: $e',
        mensaje: 'Error al conectar Drive',
      );
      return false;
    }
  }

  /// Cierra la sesión de Google Drive en el dispositivo.
  static Future<void> desconectarGoogleDrive() async {
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    estado.value = const DriveSyncState();
    actualizarContadores();
  }

  /// Sincroniza en segundo plano todos los previos cuyo PDF aún no está en Drive.
  /// Retorna cuántos previos quedaron respaldados en esta corrida.
  static Future<int> sincronizarPendientes() async {
    if (_syncEnCurso) return 0;
    if (!Hive.isBoxOpen('previos')) return 0;

    actualizarContadores();

    GoogleSignInAccount? account = _googleSignIn.currentUser;
    if (account == null) {
      try {
        account = await _googleSignIn.signInSilently();
      } catch (_) {}
    }
    if (account == null) {
      return 0;
    }

    final box = Hive.box('previos');
    final keysPendientes = <dynamic>[];
    for (final k in box.keys) {
      final raw = box.get(k);
      if (raw is! Map) continue;
      if (raw['driveRespaldado'] == true) continue;
      if (tieneFotosLocalesValidas(raw)) {
        keysPendientes.add(k);
      }
    }

    if (keysPendientes.isEmpty) {
      estado.value = estado.value.copyWith(
        emailConectado: account.email,
        sincronizando: false,
        mensaje: 'Todos los previos estan respaldados en Drive',
        clearError: true,
      );
      actualizarContadores();
      return 0;
    }

    _syncEnCurso = true;
    int subidos = 0;

    try {
      final headers = await account.authHeaders;
      final client = http.Client();
      try {
        // Cache en memoria de IDs de carpetas durante el lote para minimizar llamadas HTTP
        final cacheCarpetas = <String, String>{};

        for (int idx = 0; idx < keysPendientes.length; idx++) {
          final key = keysPendientes[idx];
          final raw = box.get(key);
          if (raw is! Map) continue;
          final previo = Map<String, dynamic>.from(raw);
          final ref = (previo['referencia'] ?? 'Previo').toString();

          estado.value = estado.value.copyWith(
            sincronizando: true,
            mensaje:
                'Respaldando en Drive (${idx + 1}/${keysPendientes.length}): $ref',
            clearError: true,
          );

          final exito = await _respaldarUnPrevio(
            box: box,
            boxKey: key,
            previo: previo,
            headers: headers,
            client: client,
            cacheCarpetas: cacheCarpetas,
          );
          if (exito) subidos++;
        }
      } finally {
        client.close();
      }

      actualizarContadores();
      final restan = estado.value.pendientes;
      estado.value = estado.value.copyWith(
        sincronizando: false,
        mensaje: restan == 0
            ? 'Drive al dia (${estado.value.respaldados} respaldados)'
            : 'Subidos $subidos; quedan $restan pendientes',
      );
      return subidos;
    } catch (e) {
      debugPrint('[DriveBackupService] Error en sincronizarPendientes: $e');
      actualizarContadores();
      estado.value = estado.value.copyWith(
        sincronizando: false,
        error: 'No se pudo completar el respaldo (revisa tu conexion): $e',
        mensaje: 'Respaldo pausado',
      );
      return subidos;
    } finally {
      _syncEnCurso = false;
    }
  }

  static Future<bool> _respaldarUnPrevio({
    required Box box,
    required dynamic boxKey,
    required Map<String, dynamic> previo,
    required Map<String, String> headers,
    required http.Client client,
    required Map<String, String> cacheCarpetas,
  }) async {
    List<File> pdfs = <File>[];
    try {
      // 1. Carpeta con el nombre de la persona registrada en la app
      final carpetaPersona = obtenerNombreCarpetaUsuario(previo);
      final keyRaiz = 'root::$carpetaPersona';
      final idCarpetaPersona = cacheCarpetas[keyRaiz] ??
          await _obtenerOCrearCarpeta(
            nombre: carpetaPersona,
            parentId: null,
            headers: headers,
            client: client,
          );
      cacheCarpetas[keyRaiz] = idCarpetaPersona;

      // 2. Subcarpeta del mes del previo (ej. "2026-12 Diciembre")
      final fechaPrevio = obtenerFechaPrevio(previo);
      final carpetaMes = obtenerNombreCarpetaMes(fechaPrevio);
      final keyMes = '$idCarpetaPersona::$carpetaMes';
      final idCarpetaMes = cacheCarpetas[keyMes] ??
          await _obtenerOCrearCarpeta(
            nombre: carpetaMes,
            parentId: idCarpetaPersona,
            headers: headers,
            client: client,
          );
      cacheCarpetas[keyMes] = idCarpetaMes;

      // 3. Generar PDF(s) del previo en Isolate
      pdfs = await PdfServicePrevio.generarArchivosPdfSilencioso(previo);
      if (pdfs.isEmpty) {
        return false;
      }

      // 4. Subir cada parte PDF a la subcarpeta mensual mediante carga resumible
      final nuevosIds = <String>[];
      for (final pdfFile in pdfs) {
        final nombreArchivo = pdfFile.uri.pathSegments.last;
        final idSubido = await _subirArchivoResumable(
          archivo: pdfFile,
          nombreDestino: nombreArchivo,
          folderId: idCarpetaMes,
          headers: headers,
          client: client,
        );
        nuevosIds.add(idSubido);
      }

      // 5. Si el previo fue editado y tenía PDFs viejos en Drive, limpiar los anteriores
      final idsAnteriores = List<String>.from(previo['driveFileIds'] ?? []);
      for (final oldId in idsAnteriores) {
        if (!nuevosIds.contains(oldId)) {
          await _eliminarArchivoDriveSilencioso(oldId, headers, client);
        }
      }

      // 6. Marcar previo como respaldado en Hive
      final actualizado = Map<String, dynamic>.from(
        (box.get(boxKey) as Map?) ?? previo,
      );
      actualizado['driveRespaldado'] = true;
      actualizado['driveRespaldadoEn'] = DateTime.now().toIso8601String();
      actualizado['driveCarpetaUsuario'] = carpetaPersona;
      actualizado['driveCarpetaMes'] = carpetaMes;
      actualizado['driveFileIds'] = nuevosIds;
      await box.put(boxKey, actualizado);

      debugPrint(
        '[DriveBackupService] Previo respaldado en Drive: '
        '$carpetaPersona / $carpetaMes (${nuevosIds.length} PDF)',
      );
      return true;
    } catch (e) {
      debugPrint('[DriveBackupService] Error respaldando previo $boxKey: $e');
      return false;
    } finally {
      for (final f in pdfs) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  static Future<String> _obtenerOCrearCarpeta({
    required String nombre,
    required String? parentId,
    required Map<String, String> headers,
    required http.Client client,
  }) async {
    final limpio = nombre.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
    final parentClause =
        parentId != null ? "'$parentId' in parents" : "'root' in parents";
    final q =
        "mimeType='application/vnd.google-apps.folder' and name='$limpio' and $parentClause and trashed=false";

    final searchUri = Uri.https(
      'www.googleapis.com',
      '/drive/v3/files',
      <String, String>{
        'q': q,
        'fields': 'files(id,name)',
        'spaces': 'drive',
        'pageSize': '1',
      },
    );

    final searchResp = await client
        .get(searchUri, headers: headers)
        .timeout(const Duration(seconds: 20));
    if (searchResp.statusCode == 200) {
      final body = jsonDecode(searchResp.body) as Map<String, dynamic>;
      final files = (body['files'] as List?) ?? const [];
      if (files.isNotEmpty) {
        return (files.first as Map)['id'].toString();
      }
    } else {
      throw Exception(
        'Error consultando carpetas en Drive (${searchResp.statusCode})',
      );
    }

    final createUri = Uri.https('www.googleapis.com', '/drive/v3/files');
    final payload = <String, dynamic>{
      'name': nombre,
      'mimeType': 'application/vnd.google-apps.folder',
      if (parentId != null) 'parents': <String>[parentId],
    };

    final createResp = await client
        .post(
          createUri,
          headers: <String, String>{
            ...headers,
            'Content-Type': 'application/json; charset=UTF-8',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 20));

    if (createResp.statusCode == 200 || createResp.statusCode == 201) {
      final created = jsonDecode(createResp.body) as Map<String, dynamic>;
      return created['id'].toString();
    }
    throw Exception(
      'No se pudo crear la carpeta "$nombre" en Drive (${createResp.statusCode})',
    );
  }

  static Future<String> _subirArchivoResumable({
    required File archivo,
    required String nombreDestino,
    required String folderId,
    required Map<String, String> headers,
    required http.Client client,
  }) async {
    final length = await archivo.length();
    final initUri = Uri.parse(
      'https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable',
    );

    final meta = <String, dynamic>{
      'name': nombreDestino,
      'parents': <String>[folderId],
    };

    final initResp = await client
        .post(
          initUri,
          headers: <String, String>{
            ...headers,
            'Content-Type': 'application/json; charset=UTF-8',
            'X-Upload-Content-Type': 'application/pdf',
            'X-Upload-Content-Length': '$length',
          },
          body: jsonEncode(meta),
        )
        .timeout(const Duration(seconds: 25));

    if (initResp.statusCode != 200) {
      throw Exception(
        'Error iniciando subida a Drive (${initResp.statusCode}): ${initResp.body}',
      );
    }

    final uploadUrl = initResp.headers['location'];
    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw Exception('Drive no devolvio URL de subida resumible.');
    }

    final bytes = await archivo.readAsBytes();
    final putResp = await client
        .put(
          Uri.parse(uploadUrl),
          headers: <String, String>{
            'Content-Type': 'application/pdf',
            'Content-Length': '${bytes.length}',
          },
          body: bytes,
        )
        .timeout(const Duration(minutes: 4));

    if (putResp.statusCode == 200 || putResp.statusCode == 201) {
      final data = jsonDecode(putResp.body) as Map<String, dynamic>;
      return data['id'].toString();
    }
    throw Exception(
      'Error subiendo PDF a Drive (${putResp.statusCode}): ${putResp.body}',
    );
  }

  static Future<void> _eliminarArchivoDriveSilencioso(
    String fileId,
    Map<String, String> headers,
    http.Client client,
  ) async {
    try {
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files/$fileId');
      await client
          .delete(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
    } catch (_) {}
  }
}

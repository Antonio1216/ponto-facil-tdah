import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

final FlutterLocalNotificationsPlugin notificacoesPlugin =
    FlutterLocalNotificationsPlugin();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  tz.setLocalLocation(tz.getLocation('America/Fortaleza'));

  const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  const initSettings = InitializationSettings(android: androidInit);
  await notificacoesPlugin.initialize(initSettings);

  runApp(const PontoManualTDAHApp());
}

class PontoManualTDAHApp extends StatelessWidget {
  const PontoManualTDAHApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ponto Fácil TDAH',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF121212),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF00E676),
          secondary: Color(0xFF40C4FF),
        ),
      ),
      home: const TelaPontoManual(),
    );
  }
}

class TelaPontoManual extends StatefulWidget {
  const TelaPontoManual({super.key});

  @override
  State<TelaPontoManual> createState() => _TelaPontoManualState();
}

class _TelaPontoManualState extends State<TelaPontoManual> {
  DateTime _dataSelecionada = DateTime.now();

  // Mapa: "YYYY-MM-DD" -> Lista de 6 strings ("HH:mm" ou "")
  // 0 = Entrada, 1 = Saída, 2 = Entrada Extra, 3 = Saída Extra
  Map<String, List<String>> _registros = {};

  // Datas "YYYY-MM-DD" com lançamento confirmado/salvo + hora do salvamento
  Map<String, String> _diasSalvos = {};

  // Datas "YYYY-MM-DD" marcadas manualmente como falta/folga a compensar
  Set<String> _diasFalta = {};

  // Datas "YYYY-MM-DD" onde o usuário desativou manualmente o almoço automático
  Set<String> _diasSemAlmoco = {};

  // Datas "YYYY-MM-DD" de 24/12, 31/12 ou Quarta de Cinzas isentas da cobrança anual
  Set<String> _diasRecessoIsento = {};

  // Dados do colaborador para o relatório PDF
  String _nomeColaborador = '';
  String _matriculaColaborador = '';
  String _funcaoColaborador = '';
  String _setorColaborador = '';

  // Dados contratuais: Horário de Trabalho, Data de Contratação e Ciclos de Férias Gozados
  String _horarioEntradaPadrao = '07:30';
  String _horarioSaidaPadrao = '17:30';
  String _intervaloInicioPadrao = '12:00';
  String _intervaloFimPadrao = '13:30';
  String _dataContratacaoStr = ''; // Formato YYYY-MM-DD
  Set<String> _ciclosFeriasGozadas = {}; // Ex: {'1', '2'}

  // Configuração dos 2 alarmes (segunda a sexta)
  bool _alarmeEntradaAtivo = false;
  String _horaAlarmeEntrada = '08:05';
  bool _alarmeSaidaAtivo = false;
  String _horaAlarmeSaida = '17:35';

  // Meta diária em minutos (510 = 08:30 | 480 = 08:00 | 528 = 08:48 | 360 = 06:00)
  // 08:30 é a jornada de 07:30 às 17:30 com 1h30 de almoço.
  int _metaDiariaMinutos = 510;

  // true = Banco acumulado do Ano (inclui 24/12, 31/12 e Quarta de Cinzas) | false = Apenas Mês atual
  bool _visaoAnual = true;

  bool _mostrarTurnoExtra = false;
  bool _carregando = true;

  @override
  void initState() {
    super.initState();
    _carregarDados().then((_) => _migrarAlarmesParaDiasUteis());
  }

  Future<void> _carregarDados() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString('registros_ponto_v1');
    final salvosJson = prefs.getString('dias_salvos_v1');
    final faltasLista = prefs.getStringList('dias_falta_v1');
    final semAlmocoLista = prefs.getStringList('dias_sem_almoco_v1');
    final recessoIsentoLista = prefs.getStringList('dias_recesso_isento_v1');
    final ciclosGozadosLista = prefs.getStringList('ciclos_ferias_gozadas_v1');
    final metaSalva = prefs.getInt('meta_diaria_minutos');
    final visaoAnualSalva = prefs.getBool('visao_anual_v1');

    // Dados ilegíveis não podem travar o app ao abrir: nesse caso começa vazio (dá para restaurar um backup).
    if (jsonString != null) {
      try {
        final Map<String, dynamic> decodificado = jsonDecode(jsonString);
        _registros = decodificado.map(
          (key, value) => MapEntry(key, List<String>.from(value)),
        );
      } catch (_) {}
    }

    if (salvosJson != null) {
      try {
        final Map<String, dynamic> decodSalvos = jsonDecode(salvosJson);
        _diasSalvos = decodSalvos.map(
          (key, value) => MapEntry(key, value.toString()),
        );
      } catch (_) {}
    }

    if (faltasLista != null) _diasFalta = faltasLista.toSet();
    if (semAlmocoLista != null) _diasSemAlmoco = semAlmocoLista.toSet();
    if (recessoIsentoLista != null) _diasRecessoIsento = recessoIsentoLista.toSet();
    if (ciclosGozadosLista != null) _ciclosFeriasGozadas = ciclosGozadosLista.toSet();
    if (metaSalva != null) _metaDiariaMinutos = metaSalva;
    if (visaoAnualSalva != null) _visaoAnual = visaoAnualSalva;

    _nomeColaborador = prefs.getString('colab_nome') ?? '';
    _matriculaColaborador = prefs.getString('colab_matricula') ?? '';
    _funcaoColaborador = prefs.getString('colab_funcao') ?? '';
    _setorColaborador = prefs.getString('colab_setor') ?? '';

    _horarioEntradaPadrao = prefs.getString('contrato_entrada') ?? '07:30';
    _horarioSaidaPadrao = prefs.getString('contrato_saida') ?? '17:30';
    _intervaloInicioPadrao = prefs.getString('contrato_int_inicio') ?? '12:00';
    _intervaloFimPadrao = prefs.getString('contrato_int_fim') ?? '13:30';
    _dataContratacaoStr = prefs.getString('contrato_data_admissao') ?? '';

    // A jornada real é 07:30–17:30. Quem ainda tem o padrão antigo (08:00–17:30, meta 08:00)
    // passa uma única vez para 07:30 e meta 08:30; quem já mudou o horário não é afetado.
    if (prefs.getBool('jornada_0730_v1') != true) {
      if (_horarioEntradaPadrao == '08:00' &&
          _horarioSaidaPadrao == '17:30' &&
          _metaDiariaMinutos == 480) {
        _horarioEntradaPadrao = '07:30';
        _metaDiariaMinutos = 510;
        await prefs.setString('contrato_entrada', _horarioEntradaPadrao);
        await prefs.setInt('meta_diaria_minutos', _metaDiariaMinutos);
      }
      await prefs.setBool('jornada_0730_v1', true);
    }

    _alarmeEntradaAtivo = prefs.getBool('alarme_entrada_ativo') ?? false;
    _horaAlarmeEntrada = prefs.getString('alarme_entrada_hora') ?? '08:05';
    _alarmeSaidaAtivo = prefs.getBool('alarme_saida_ativo') ?? false;
    _horaAlarmeSaida = prefs.getString('alarme_saida_hora') ?? '17:35';

    setState(() {
      _carregando = false;
      _verificarTurnoExtraNaData();
    });
  }

  // Quem atualizou de uma versão antiga ainda tem alarmes diários (inclusive no fim de semana).
  // Reagenda uma vez ao abrir, sem pedir permissões de novo.
  Future<void> _migrarAlarmesParaDiasUteis() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('alarmes_dias_uteis_v1') == true) return;
    try {
      if (_alarmeEntradaAtivo || _alarmeSaidaAtivo) {
        await _sincronizarAlarmes(pedirPermissoes: false);
      } else {
        await _cancelarAlarmes();
      }
      await prefs.setBool('alarmes_dias_uteis_v1', true);
    } catch (_) {
      // Sem permissão de alarme exato: tenta de novo na próxima abertura.
    }
  }

  Future<void> _salvarDados() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('registros_ponto_v1', jsonEncode(_registros));
    await prefs.setString('dias_salvos_v1', jsonEncode(_diasSalvos));
    await prefs.setStringList('dias_falta_v1', _diasFalta.toList());
    await prefs.setStringList('dias_sem_almoco_v1', _diasSemAlmoco.toList());
    await prefs.setStringList('dias_recesso_isento_v1', _diasRecessoIsento.toList());
    await prefs.setStringList('ciclos_ferias_gozadas_v1', _ciclosFeriasGozadas.toList());
    await prefs.setInt('meta_diaria_minutos', _metaDiariaMinutos);
    await prefs.setBool('visao_anual_v1', _visaoAnual);

    await prefs.setString('colab_nome', _nomeColaborador);
    await prefs.setString('colab_matricula', _matriculaColaborador);
    await prefs.setString('colab_funcao', _funcaoColaborador);
    await prefs.setString('colab_setor', _setorColaborador);

    await prefs.setString('contrato_entrada', _horarioEntradaPadrao);
    await prefs.setString('contrato_saida', _horarioSaidaPadrao);
    await prefs.setString('contrato_int_inicio', _intervaloInicioPadrao);
    await prefs.setString('contrato_int_fim', _intervaloFimPadrao);
    await prefs.setString('contrato_data_admissao', _dataContratacaoStr);

    await prefs.setBool('alarme_entrada_ativo', _alarmeEntradaAtivo);
    await prefs.setString('alarme_entrada_hora', _horaAlarmeEntrada);
    await prefs.setBool('alarme_saida_ativo', _alarmeSaidaAtivo);
    await prefs.setString('alarme_saida_hora', _horaAlarmeSaida);
  }

  // --- BACKUP: todos os dados do app viram um texto que o usuário copia e guarda onde quiser ---
  static const _marcaBackup = 'ponto_facil_tdah';

  Future<String> _gerarTextoBackup() async {
    await _salvarDados();
    final prefs = await SharedPreferences.getInstance();
    final dados = <String, dynamic>{};
    for (final chave in prefs.getKeys()) {
      dados[chave] = prefs.get(chave);
    }
    return jsonEncode({
      'app': _marcaBackup,
      'versao': 1,
      'criadoEm': DateTime.now().toIso8601String(),
      'dados': dados,
    });
  }

  // Devolve null se deu certo, ou a mensagem de erro.
  Future<String?> _restaurarTextoBackup(String texto) async {
    // Aceita o texto com sobras em volta (ex.: data e nome do WhatsApp ao copiar a mensagem).
    final inicio = texto.indexOf('{');
    final fim = texto.lastIndexOf('}');
    if (inicio < 0 || fim <= inicio) return 'O texto colado não é um backup.';
    Map<String, dynamic> backup;
    try {
      backup = jsonDecode(texto.substring(inicio, fim + 1)) as Map<String, dynamic>;
    } catch (_) {
      return 'O texto colado está incompleto ou não é um backup.';
    }
    if (backup['app'] != _marcaBackup || backup['dados'] is! Map) {
      return 'Este texto não é um backup do Ponto Fácil TDAH.';
    }

    final dados = Map<String, dynamic>.from(backup['dados'] as Map);
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    for (final entrada in dados.entries) {
      final v = entrada.value;
      if (v is bool) {
        await prefs.setBool(entrada.key, v);
      } else if (v is int) {
        await prefs.setInt(entrada.key, v);
      } else if (v is double) {
        await prefs.setDouble(entrada.key, v);
      } else if (v is String) {
        await prefs.setString(entrada.key, v);
      } else if (v is List) {
        await prefs.setStringList(entrada.key, v.map((e) => e.toString()).toList());
      }
    }

    // Zera o que está na memória para não sobrar nada da versão anterior.
    _registros = {};
    _diasSalvos = {};
    _diasFalta = {};
    _diasSemAlmoco = {};
    _diasRecessoIsento = {};
    _ciclosFeriasGozadas = {};
    await _carregarDados();
    if (_alarmeEntradaAtivo || _alarmeSaidaAtivo) {
      await _sincronizarAlarmes();
    } else {
      await _cancelarAlarmes();
    }
    return null;
  }

  void _abrirBackup() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(Icons.save_alt_rounded, color: Colors.amberAccent, size: 24),
                    SizedBox(width: 10),
                    Text('Backup dos Dados',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'Seus registros ficam só neste celular. Copie o backup e cole numa conversa '
                  'com você mesmo no WhatsApp, num e-mail ou no bloco de notas.',
                  style: TextStyle(color: Colors.white70, height: 1.35),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00C853),
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('1. Copiar backup',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: () async {
                    final texto = await _gerarTextoBackup();
                    await Clipboard.setData(ClipboardData(text: texto));
                    if (!mounted) return;
                    Navigator.of(sheetContext).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('📋 Backup copiado! Agora cole e envie para você mesmo.'),
                        backgroundColor: Color(0xFF00C853),
                        duration: Duration(seconds: 4),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.amberAccent,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.restore_rounded),
                  label: const Text('2. Restaurar backup'),
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    _abrirRestaurarBackup();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _abrirRestaurarBackup() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (dialogContext) {
        String? erro;
        bool restaurando = false;
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E1E1E),
              title: const Text('Restaurar backup'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Copie o texto do backup e toque em "Colar". '
                      'Atenção: os dados atuais do app serão substituídos.',
                      style: TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.content_paste_rounded),
                      label: const Text('Colar'),
                      onPressed: () async {
                        final clip = await Clipboard.getData(Clipboard.kTextPlain);
                        setDialogState(() {
                          ctrl.text = clip?.text ?? '';
                          erro = null;
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: ctrl,
                      maxLines: 4,
                      style: const TextStyle(fontSize: 11),
                      decoration: InputDecoration(
                        hintText: 'O backup aparece aqui',
                        errorText: erro,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: restaurando ? null : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  onPressed: restaurando
                      ? null
                      : () async {
                          setDialogState(() => restaurando = true);
                          final falha = await _restaurarTextoBackup(ctrl.text);
                          if (falha != null) {
                            setDialogState(() {
                              erro = falha;
                              restaurando = false;
                            });
                            return;
                          }
                          if (!mounted) return;
                          Navigator.of(dialogContext).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('✅ Backup restaurado!'),
                              backgroundColor: Color(0xFF00C853),
                            ),
                          );
                        },
                  child: Text(restaurando ? 'Restaurando...' : 'Restaurar'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _chaveData(DateTime data) {
    final y = data.year.toString();
    final m = data.month.toString().padLeft(2, '0');
    final d = data.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  DateTime? _parseChaveData(String chave) {
    if (chave.isEmpty || !chave.contains('-')) return null;
    final p = chave.split('-');
    if (p.length != 3) return null;
    final y = int.tryParse(p[0]);
    final m = int.tryParse(p[1]);
    final d = int.tryParse(p[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  String _formatarDataBR(DateTime data) {
    return '${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}/${data.year}';
  }

  // --- DIAS DE DÉBITO ANUAL ---
  // 24/12 e 31/12 descontam 08h30 cada, e a Quarta-feira de Cinzas desconta 09h30 (total 26h30).
  static const int _debitoNatalAnoNovoMin = 8 * 60 + 30;
  static const int _debitoQuartaCinzasMin = 9 * 60 + 30;

  // Páscoa pelo algoritmo de Meeus/Jones/Butcher; a Quarta de Cinzas cai 46 dias antes.
  DateTime _quartaDeCinzas(int ano) {
    final a = ano % 19, b = ano ~/ 100, c = ano % 100;
    final d = b ~/ 4, e = b % 4, f = (b + 8) ~/ 25, g = (b - f + 1) ~/ 3;
    final h = (19 * a + b - d - g + 15) % 30;
    final i = c ~/ 4, k = c % 4;
    final l = (32 + 2 * e + 2 * i - h - k) % 7;
    final m = (a + 11 * h + 22 * l) ~/ 451;
    final mes = (h + l - 7 * m + 114) ~/ 31;
    final dia = ((h + l - 7 * m + 114) % 31) + 1;
    return DateTime(ano, mes, dia - 46);
  }

  bool _ehChaveQuartaDeCinzas(String chave) {
    final data = _parseChaveData(chave);
    return data != null && _chaveData(_quartaDeCinzas(data.year)) == chave;
  }

  bool _ehDataRecessoAnual(DateTime data) {
    return _ehChaveRecessoAnual(_chaveData(data));
  }

  bool _ehChaveRecessoAnual(String chave) {
    return chave.endsWith('-12-24') || chave.endsWith('-12-31') || _ehChaveQuartaDeCinzas(chave);
  }

  int _debitoRecesso(String chave) {
    return _ehChaveQuartaDeCinzas(chave) ? _debitoQuartaCinzasMin : _debitoNatalAnoNovoMin;
  }

  String _nomeRecesso(String chave) {
    return _ehChaveQuartaDeCinzas(chave) ? 'Quarta de Cinzas' : 'Recesso Anual';
  }

  // Dias de débito que caem no ano (mes == null) ou no mês informado.
  List<String> _chavesRecessoNoPeriodo(int ano, int? mes) {
    final todas = [
      _chaveData(_quartaDeCinzas(ano)),
      '$ano-12-24',
      '$ano-12-31',
    ];
    if (mes == null) return todas;
    final prefixoMes = '$ano-${mes.toString().padLeft(2, '0')}-';
    return todas.where((c) => c.startsWith(prefixoMes)).toList();
  }

  bool _recessoAtivoNaChave(String chave) {
    return _ehChaveRecessoAnual(chave) &&
        !_diasRecessoIsento.contains(chave) &&
        !_registros.containsKey(chave) &&
        !_diasFalta.contains(chave);
  }

  List<String> _obterMarcacoesDoDia(DateTime data) {
    final chave = _chaveData(data);
    final lista = List<String>.from(_registros[chave] ?? ['', '', '', '', '', '']);
    if (lista[1].isEmpty && lista[2].isEmpty && lista[3].isNotEmpty) {
      lista[1] = lista[3];
      lista[3] = '';
    }
    return lista;
  }

  void _verificarTurnoExtraNaData() {
    final lista = _obterMarcacoesDoDia(_dataSelecionada);
    _mostrarTurnoExtra = lista[2].isNotEmpty || lista[3].isNotEmpty;
  }

  void _atualizarMarcacao(int indice, String novoHorario) {
    final chave = _chaveData(_dataSelecionada);
    final listaAtual = List<String>.from(_obterMarcacoesDoDia(_dataSelecionada));
    listaAtual[indice] = novoHorario;

    setState(() {
      if (listaAtual.every((e) => e.isEmpty)) {
        _registros.remove(chave);
        _diasSalvos.remove(chave);
      } else {
        _registros[chave] = listaAtual;
        _diasFalta.remove(chave);
        _diasSalvos.remove(chave);
      }
    });
    _salvarDados();
  }

  void _preencherComHorarioPadrao() {
    final chave = _chaveData(_dataSelecionada);
    setState(() {
      _registros[chave] = [_horarioEntradaPadrao, _horarioSaidaPadrao, '', '', '', ''];
      _diasFalta.remove(chave);
      _diasSalvos.remove(chave);
    });
    _salvarDados();
  }

  void _confirmarSalvarLancamentoDoDia() {
    final chave = _chaveData(_dataSelecionada);
    final agora = DateTime.now();
    final horaAtual =
        '${agora.hour.toString().padLeft(2, '0')}:${agora.minute.toString().padLeft(2, '0')}';

    setState(() {
      _diasSalvos[chave] = horaAtual;
    });
    _salvarDados();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('✅ Lançamento do dia salvo com sucesso ($horaAtual)!'),
        backgroundColor: const Color(0xFF00C853),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _habilitarEdicaoDoDia() {
    final chave = _chaveData(_dataSelecionada);
    setState(() {
      _diasSalvos.remove(chave);
    });
    _salvarDados();

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('✏️ Modo de edição ativado. Altere os horários e salve novamente.'),
        backgroundColor: Color(0xFF0288D1),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _alternarDiaFalta() {
    final chave = _chaveData(_dataSelecionada);
    setState(() {
      if (_diasFalta.contains(chave)) {
        _diasFalta.remove(chave);
        _diasSalvos.remove(chave);
      } else {
        _registros.remove(chave);
        _diasFalta.add(chave);
        _diasSalvos.remove(chave);
      }
    });
    _salvarDados();
  }

  void _alternarIsencaoRecessoAnual() {
    final chave = _chaveData(_dataSelecionada);
    setState(() {
      if (_diasRecessoIsento.contains(chave)) {
        _diasRecessoIsento.remove(chave);
      } else {
        _diasRecessoIsento.add(chave);
      }
    });
    _salvarDados();
  }

  void _alternarAlmocoNoDia() {
    final chave = _chaveData(_dataSelecionada);
    setState(() {
      if (_diasSemAlmoco.contains(chave)) {
        _diasSemAlmoco.remove(chave);
      } else {
        _diasSemAlmoco.add(chave);
      }
      if (_diasSalvos.containsKey(chave)) {
        _diasSalvos.remove(chave);
      }
    });
    _salvarDados();
  }

  void _alternarVisaoPeriodo() {
    setState(() {
      _visaoAnual = !_visaoAnual;
    });
    _salvarDados();
  }

  int? _paraMinutos(String horario) {
    if (horario.isEmpty || !horario.contains(':')) return null;
    final partes = horario.split(':');
    final h = int.tryParse(partes[0]);
    final m = int.tryParse(partes[1]);
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  String _minutosParaHora(int totalMinutos) {
    final ajustado = totalMinutos % (24 * 60);
    final h = (ajustado ~/ 60).toString().padLeft(2, '0');
    final m = (ajustado % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _deMinutosParaTexto(int totalMinutos, {bool mostrarSinal = false}) {
    final sinal = totalMinutos < 0 ? '-' : (mostrarSinal && totalMinutos > 0 ? '+' : '');
    final absMin = totalMinutos.abs();
    final h = (absMin ~/ 60).toString().padLeft(2, '0');
    final m = (absMin % 60).toString().padLeft(2, '0');
    return '$sinal${h}h ${m}m';
  }

  Map<String, dynamic> _obterInfoAlmocoAutomatico(String chave, List<String> marcacoes) {
    if (_diasSemAlmoco.contains(chave)) {
      return {'ativo': false, 'minutos': 0, 'saida': '', 'retorno': ''};
    }

    final inicioAlmocoMin = _paraMinutos(_intervaloInicioPadrao) ?? (12 * 60);
    final fimAlmocoMin = _paraMinutos(_intervaloFimPadrao) ?? (13 * 60 + 30);

    final ent = _paraMinutos(marcacoes[0]);
    final sai = _paraMinutos(marcacoes[1]);

    if (ent == null || sai == null) {
      return {
        'ativo': false,
        'minutos': 0,
        'saida': _intervaloInicioPadrao,
        'retorno': _intervaloFimPadrao,
      };
    }

    final int saiAjustada = sai < ent ? sai + 24 * 60 : sai;
    final int inicioSobreposicao = ent > inicioAlmocoMin ? ent : inicioAlmocoMin;
    final int fimSobreposicao = saiAjustada < fimAlmocoMin ? saiAjustada : fimAlmocoMin;
    final int desconto = fimSobreposicao - inicioSobreposicao;

    if (desconto <= 0) {
      return {'ativo': false, 'minutos': 0, 'saida': '', 'retorno': ''};
    }

    return {
      'ativo': true,
      'minutos': desconto,
      'saida': _minutosParaHora(inicioSobreposicao),
      'retorno': _minutosParaHora(fimSobreposicao),
    };
  }

  int _calcularMinutosBrutos(List<String> marcacoes) {
    int total = 0;
    for (int i = 0; i < marcacoes.length; i += 2) {
      final ent = _paraMinutos(marcacoes[i]);
      final sai = _paraMinutos(marcacoes[i + 1]);
      if (ent != null && sai != null) {
        int diff = sai - ent;
        if (diff < 0) diff += 24 * 60;
        total += diff;
      }
    }
    return total;
  }

  // --- TOLERÂNCIAS DE BATIDA (comparadas ao horário contratual) ---
  // Entrada: até 5 min de atraso ou até 10 min adiantada conta como no horário.
  // Saída: até 5 min antes ou até 10 min depois conta como no horário.
  // Passou do limite, vale a diferença inteira (6 min de atraso descontam 6 min).
  static const int _tolAtrasoEntrada = 5;
  static const int _tolEntradaAntecipada = 10;
  static const int _tolSaidaAntecipada = 5;
  static const int _tolSaidaExtra = 10;

  List<String> _aplicarTolerancias(List<String> marcacoes) {
    final ajustadas = List<String>.from(marcacoes);
    final ent = _paraMinutos(ajustadas[0]);
    final entPadrao = _paraMinutos(_horarioEntradaPadrao);
    if (ent != null && entPadrao != null) {
      final dif = ent - entPadrao; // positivo = atraso
      if (dif >= -_tolEntradaAntecipada && dif <= _tolAtrasoEntrada) {
        ajustadas[0] = _horarioEntradaPadrao;
      }
    }
    final sai = _paraMinutos(ajustadas[1]);
    final saiPadrao = _paraMinutos(_horarioSaidaPadrao);
    if (sai != null && saiPadrao != null) {
      final dif = sai - saiPadrao; // positivo = saiu depois
      if (dif >= -_tolSaidaAntecipada && dif <= _tolSaidaExtra) {
        ajustadas[1] = _horarioSaidaPadrao;
      }
    }
    return ajustadas;
  }

  int _calcularMinutosLiquidos(String chave, List<String> marcacoesReais) {
    final marcacoes = _aplicarTolerancias(marcacoesReais);
    final bruto = _calcularMinutosBrutos(marcacoes);
    if (bruto == 0) return 0;
    final almoco = _obterInfoAlmocoAutomatico(chave, marcacoes);
    final desconto = almoco['minutos'] as int;
    return bruto > desconto ? (bruto - desconto) : 0;
  }

  List<String> _obterBatidasCompletas(String chave, List<String> marcacoes) {
    final List<String> resultado = [];
    if (marcacoes[0].isNotEmpty) resultado.add(marcacoes[0]);

    final almoco = _obterInfoAlmocoAutomatico(chave, marcacoes);
    if (almoco['ativo'] == true) {
      resultado.add('${almoco['saida']} (Auto)');
      resultado.add('${almoco['retorno']} (Auto)');
    }

    if (marcacoes[1].isNotEmpty) resultado.add(marcacoes[1]);
    if (marcacoes[2].isNotEmpty) resultado.add(marcacoes[2]);
    if (marcacoes[3].isNotEmpty) resultado.add(marcacoes[3]);
    return resultado;
  }

  // --- CÁLCULO DE FÉRIAS CONFORME LEGISLAÇÃO VIGENTE (CLT ARTS. 129, 130, 134, 137 E 146) ---
  DateTime _adicionarMeses(DateTime base, int meses) {
    final totalMeses = (base.year * 12 + (base.month - 1)) + meses;
    final novoAno = totalMeses ~/ 12;
    final novoMes = (totalMeses % 12) + 1;
    final ultimoDiaDoMes = DateTime(novoAno, novoMes + 1, 0).day;
    final novoDia = base.day > ultimoDiaDoMes ? ultimoDiaDoMes : base.day;
    return DateTime(novoAno, novoMes, novoDia);
  }

  int _diasDireitoPorFaltasCLT(int faltasNoPeriodo) {
    if (faltasNoPeriodo <= 5) return 30;
    if (faltasNoPeriodo <= 14) return 24;
    if (faltasNoPeriodo <= 23) return 18;
    if (faltasNoPeriodo <= 32) return 12;
    return 0;
  }

  int _contarFaltasNoIntervalo(DateTime inicio, DateTime fim) {
    int count = 0;
    for (final chave in _diasFalta) {
      final d = _parseChaveData(chave);
      if (d != null && !d.isBefore(inicio) && !d.isAfter(fim)) {
        count++;
      }
    }
    return count;
  }

  Map<String, dynamic>? _calcularStatusFeriasCLT() {
    final contratacao = _parseChaveData(_dataContratacaoStr);
    if (contratacao == null) return null;

    final agora = DateTime.now();
    final hoje = DateTime(agora.year, agora.month, agora.day);

    if (hoje.isBefore(contratacao)) {
      return {
        'futuro': true,
        'diasParaInicio': contratacao.difference(hoje).inDays,
        'contratacaoFmt': _formatarDataBR(contratacao),
      };
    }

    // Tempo total de empresa (anos, meses, dias)
    int totalMesesEmpresa = 0;
    while (!_adicionarMeses(contratacao, totalMesesEmpresa + 1).isAfter(hoje)) {
      totalMesesEmpresa++;
    }
    final dataUltimoMesEmpresa = _adicionarMeses(contratacao, totalMesesEmpresa);
    final diasEmpresaResto = hoje.difference(dataUltimoMesEmpresa).inDays;
    final anosEmpresa = totalMesesEmpresa ~/ 12;
    final mesesEmpresaResto = totalMesesEmpresa % 12;

    final int ciclosCompletos = anosEmpresa;

    // Lista de ciclos aquisitivos já concluídos (1, 2, ...)
    final ciclosConcluidos = List.empty(growable: true);
    for (int c = 1; c <= ciclosCompletos; c++) {
      final inicioAq = _adicionarMeses(contratacao, (c - 1) * 12);
      final fimAq = _adicionarMeses(contratacao, c * 12).subtract(const Duration(days: 1));
      final limiteConcessivo =
          _adicionarMeses(contratacao, (c + 1) * 12).subtract(const Duration(days: 1));
      final faltasCiclo = _contarFaltasNoIntervalo(inicioAq, fimAq);
      final diasDireitoCiclo = _diasDireitoPorFaltasCLT(faltasCiclo);
      final diasParaDobrar = limiteConcessivo.difference(hoje).inDays;
      final gozada = _ciclosFeriasGozadas.contains(c.toString());

      ciclosConcluidos.add({
        'numero': c,
        'inicioAq': _formatarDataBR(inicioAq),
        'fimAq': _formatarDataBR(fimAq),
        'limiteConcessivo': _formatarDataBR(limiteConcessivo),
        'diasDireito': diasDireitoCiclo,
        'faltas': faltasCiclo,
        'diasParaDobrar': diasParaDobrar,
        'vencida': !gozada && diasParaDobrar < 0,
        'gozada': gozada,
      });
    }

    // Período aquisitivo em andamento
    final inicioAqAtual = _adicionarMeses(contratacao, ciclosCompletos * 12);
    final fimAqAtual =
        _adicionarMeses(contratacao, (ciclosCompletos + 1) * 12).subtract(const Duration(days: 1));
    final totalDiasAqAtual = fimAqAtual.difference(inicioAqAtual).inDays + 1;
    final diasDecorridosAqAtual = hoje.difference(inicioAqAtual).inDays + 1;
    final diasRestantesAqAtual =
        (fimAqAtual.difference(hoje).inDays + 1).clamp(0, totalDiasAqAtual);
    final progressoAqAtual = (diasDecorridosAqAtual / totalDiasAqAtual).clamp(0.0, 1.0);

    // Avos conquistados no ciclo atual (Art. 146 CLT: >= 15 dias = 1/12 avo)
    int mesesInteirosAq = 0;
    while (!_adicionarMeses(inicioAqAtual, mesesInteirosAq + 1).isAfter(hoje)) {
      mesesInteirosAq++;
    }
    final inicioFracao = _adicionarMeses(inicioAqAtual, mesesInteirosAq);
    final diasFracao = hoje.difference(inicioFracao).inDays + 1;
    final int avosAtual = (mesesInteirosAq + (diasFracao >= 15 ? 1 : 0)).clamp(0, 12);

    final faltasAqAtual = _contarFaltasNoIntervalo(inicioAqAtual, fimAqAtual);
    final diasDireitoCheioAtual = _diasDireitoPorFaltasCLT(faltasAqAtual);
    final double diasProporcionaisAtual = (diasDireitoCheioAtual * avosAtual) / 12.0;

    return {
      'futuro': false,
      'contratacaoFmt': _formatarDataBR(contratacao),
      'anosEmpresa': anosEmpresa,
      'mesesEmpresa': mesesEmpresaResto,
      'diasEmpresa': diasEmpresaResto,
      'ciclosConcluidos': ciclosConcluidos,
      'numeroCicloAtual': ciclosCompletos + 1,
      'inicioAqAtual': _formatarDataBR(inicioAqAtual),
      'fimAqAtual': _formatarDataBR(fimAqAtual),
      'diasRestantesAqAtual': diasRestantesAqAtual,
      'progressoAqAtual': progressoAqAtual,
      'avosAtual': avosAtual,
      'faltasAqAtual': faltasAqAtual,
      'diasDireitoCheioAtual': diasDireitoCheioAtual,
      'diasProporcionaisAtual': diasProporcionaisAtual,
    };
  }

  String _formatarDiasFerias(double dias) {
    if (dias == dias.roundToDouble()) {
      return '${dias.toInt()} dias';
    }
    return '${dias.toStringAsFixed(1).replaceAll('.', ',')} dias';
  }

  // --- PAINEL DE HORÁRIO DE TRABALHO, DATA DE CONTRATAÇÃO E FÉRIAS CLT ---
  void _abrirPainelContratoEFerias() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF16181D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            Future<void> selecionarHorarioContrato(String tipo) async {
              String atual = _horarioEntradaPadrao;
              if (tipo == 'saida') atual = _horarioSaidaPadrao;
              if (tipo == 'int_ini') atual = _intervaloInicioPadrao;
              if (tipo == 'int_fim') atual = _intervaloFimPadrao;

              final mins = _paraMinutos(atual) ?? 480;
              final picked = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(hour: mins ~/ 60, minute: mins % 60),
              );
              if (picked != null) {
                final fmt =
                    '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                setModalState(() {
                  if (tipo == 'entrada') _horarioEntradaPadrao = fmt;
                  if (tipo == 'saida') _horarioSaidaPadrao = fmt;
                  if (tipo == 'int_ini') _intervaloInicioPadrao = fmt;
                  if (tipo == 'int_fim') _intervaloFimPadrao = fmt;
                });
                setState(() {});
                await _salvarDados();
              }
            }

            Future<void> selecionarDataContratacao() async {
              final inicial = _parseChaveData(_dataContratacaoStr) ?? DateTime.now();
              final picked = await showDatePicker(
                context: context,
                initialDate: inicial,
                firstDate: DateTime(1980),
                lastDate: DateTime(2035),
              );
              if (picked != null) {
                setModalState(() {
                  _dataContratacaoStr = _chaveData(picked);
                });
                setState(() {});
                await _salvarDados();
              }
            }

            final cargaContratualMin =
                _calcularMinutosLiquidos('preview', [_horarioEntradaPadrao, _horarioSaidaPadrao, '', '', '', '']);
            final statusFerias = _calcularStatusFeriasCLT();

            return DraggableScrollableSheet(
              initialChildSize: 0.88,
              minChildSize: 0.55,
              maxChildSize: 0.95,
              expand: false,
              builder: (context, scrollController) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                  child: ListView(
                    controller: scrollController,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Row(
                        children: [
                          Icon(Icons.beach_access_rounded, color: Color(0xFF00E676), size: 24),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Horário, Contratação & Férias (CLT)',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // SEÇÃO 1: HORÁRIO DE TRABALHO CONTRATUAL
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF20242C),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'HORÁRIO DE TRABALHO CONTRATUAL',
                                  style: TextStyle(
                                    fontSize: 11,
                                    letterSpacing: 1.0,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF40C4FF),
                                  ),
                                ),
                                Text(
                                  'Carga: ${_deMinutosParaTexto(cargaContratualMin)}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF00E676),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: _botaoHorarioMini(
                                    'Entrada',
                                    _horarioEntradaPadrao,
                                    () => selecionarHorarioContrato('entrada'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _botaoHorarioMini(
                                    'Início Almoço',
                                    _intervaloInicioPadrao,
                                    () => selecionarHorarioContrato('int_ini'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _botaoHorarioMini(
                                    'Fim Almoço',
                                    _intervaloFimPadrao,
                                    () => selecionarHorarioContrato('int_fim'),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _botaoHorarioMini(
                                    'Saída',
                                    _horarioSaidaPadrao,
                                    () => selecionarHorarioContrato('saida'),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // SEÇÃO 2: DATA DE CONTRATAÇÃO
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF20242C),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'DATA DE CONTRATAÇÃO (ADMISSÃO)',
                                    style: TextStyle(
                                      fontSize: 11,
                                      letterSpacing: 1.0,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.amberAccent,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    statusFerias == null
                                        ? 'Toque ao lado para informar a data'
                                        : '${statusFerias['contratacaoFmt']}',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  if (statusFerias != null && statusFerias['futuro'] == false)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        'Tempo de casa: ${statusFerias['anosEmpresa']}a, ${statusFerias['mesesEmpresa']}m e ${statusFerias['diasEmpresa']}d',
                                        style: const TextStyle(
                                            fontSize: 12, color: Colors.white60),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF40C4FF),
                                foregroundColor: Colors.black,
                              ),
                              icon: const Icon(Icons.calendar_today, size: 16),
                              label: Text(
                                statusFerias == null ? 'Definir' : 'Alterar',
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              onPressed: selecionarDataContratacao,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // SEÇÃO 3: CONTAGEM DE FÉRIAS CONFORME LEGISLAÇÃO VIGENTE (CLT)
                      if (statusFerias == null)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1B2320),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFF00E676).withOpacity(0.4)),
                          ),
                          child: const Text(
                            '📅 Informe sua Data de Contratação acima para calcular automaticamente seu período aquisitivo, avos conquistados, dias proporcionais e prazo limite concessivo conforme a CLT.',
                            style: TextStyle(fontSize: 13, color: Colors.white70, height: 1.35),
                          ),
                        )
                      else if (statusFerias['futuro'] == true)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF20242C),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Text(
                            '⏳ Contrato inicia em ${statusFerias['contratacaoFmt']} (faltam ${statusFerias['diasParaInicio']} dias). A contagem do 1º período aquisitivo começa na admissão.',
                            style: const TextStyle(fontSize: 13, color: Colors.amberAccent),
                          ),
                        )
                      else ...[
                        // Card do Período Aquisitivo em Andamento
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF182C25), Color(0xFF151E24)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFF00E676).withOpacity(0.5)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${statusFerias['numeroCicloAtual']}º PERÍODO AQUISITIVO (EM CURSO)',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      letterSpacing: 0.9,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF00E676),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF00E676).withOpacity(0.2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${statusFerias['avosAtual']}/12 avos',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFF00E676),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                '${statusFerias['inicioAqAtual']} até ${statusFerias['fimAqAtual']}',
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: statusFerias['progressoAqAtual'] as double,
                                  minHeight: 8,
                                  backgroundColor: Colors.white12,
                                  valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF00E676)),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Faltam ${statusFerias['diasRestantesAqAtual']} dias p/ completar 12 meses',
                                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                                  ),
                                  Text(
                                    'Proporcional: ${_formatarDiasFerias(statusFerias['diasProporcionaisAtual'] as double)}',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF40C4FF),
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 16, color: Colors.white12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Direito integral do ciclo (Art. 130 CLT): ${statusFerias['diasDireitoCheioAtual']} dias',
                                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                                  ),
                                  Text(
                                    'Faltas: ${statusFerias['faltasAqAtual']}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: (statusFerias['faltasAqAtual'] as int) > 5
                                          ? Colors.redAccent
                                          : Colors.white54,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),

                        // Lista de Períodos Aquisitivos já Concluídos (Disponíveis / Gozados / Concessivo)
                        if ((statusFerias['ciclosConcluidos'] as List).isNotEmpty) ...[
                          const SizedBox(height: 12),
                          const Text(
                            'PERÍODOS AQUISITIVOS CONCLUÍDOS (PERÍODO CONCESSIVO)',
                            style: TextStyle(
                              fontSize: 11,
                              letterSpacing: 0.9,
                              fontWeight: FontWeight.bold,
                              color: Colors.white60,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ...(statusFerias['ciclosConcluidos'] as List).reversed.map((ciclo) {
                            final numStr = ciclo['numero'].toString();
                            final gozada = ciclo['gozada'] as bool;
                            final vencida = ciclo['vencida'] as bool;
                            final diasParaDobrar = ciclo['diasParaDobrar'] as int;

                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF20242C),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: gozada
                                      ? Colors.white12
                                      : (vencida ? Colors.redAccent : Colors.amberAccent),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${ciclo['numero']}º Ciclo (${ciclo['inicioAq']} a ${ciclo['fimAq']})',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold, fontSize: 13),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          gozada
                                              ? '✅ Férias já usufruídas (${ciclo['diasDireito']} dias)'
                                              : (vencida
                                                  ? '🚨 Prazo concessivo vencido (${ciclo['limiteConcessivo']}) • Sujeito a dobra (Art. 137 CLT)'
                                                  : '🏖️ Disponível: ${ciclo['diasDireito']} dias • Tirar até ${ciclo['limiteConcessivo']} ($diasParaDobrar d)'),
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: gozada
                                                ? const Color(0xFF00E676)
                                                : (vencida
                                                    ? Colors.redAccent
                                                    : Colors.amberAccent),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  TextButton(
                                    onPressed: () async {
                                      setModalState(() {
                                        if (gozada) {
                                          _ciclosFeriasGozadas.remove(numStr);
                                        } else {
                                          _ciclosFeriasGozadas.add(numStr);
                                        }
                                      });
                                      setState(() {});
                                      await _salvarDados();
                                    },
                                    child: Text(
                                      gozada ? 'Reabrir' : 'Marcar\nGozada',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],

                        const SizedBox(height: 10),
                        // Resumo Legal CLT
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1C1F26),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white10),
                          ),
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '⚖️ Regras Vigentes (CLT)',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12.5,
                                    color: Color(0xFF40C4FF)),
                              ),
                              SizedBox(height: 4),
                              Text(
                                '• Aquisição (Art. 129/146): 1/12 avo por mês trabalhado (fração ≥ 15 dias = mês integral).\n'
                                '• Faltas Injustificadas (Art. 130): até 5 faltas = 30d; 6 a 14 = 24d; 15 a 23 = 18d; 24 a 32 = 12d.\n'
                                '• Concessão (Art. 134): Empregador tem até 12 meses após o período aquisitivo para conceder.\n'
                                '• Fracionamento (Art. 134 §1º): Até 3 períodos (1º ≥ 14 dias; demais ≥ 5 dias cada).\n'
                                '• Abono Pecuniário (Art. 143): Conversão de até 1/3 (10 dias) em dinheiro.',
                                style: TextStyle(fontSize: 11, color: Colors.white60, height: 1.35),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _botaoHorarioMini(String label, String hora, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF2A303B),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 9.5, color: Colors.white60),
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 3),
            Text(
              hora,
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Map<String, int> _calcularResumoPeriodo({required bool anual}) {
    int positivos = 0;
    int negativos = 0;
    final anoStr = _dataSelecionada.year.toString();
    final prefixo = anual
        ? '$anoStr-'
        : '$anoStr-${_dataSelecionada.month.toString().padLeft(2, '0')}-';

    final Set<String> todasChaves = {
      ..._registros.keys.where((k) => k.startsWith(prefixo)),
      ..._diasFalta.where((k) => k.startsWith(prefixo)),
    };

    todasChaves.addAll(
        _chavesRecessoNoPeriodo(_dataSelecionada.year, anual ? null : _dataSelecionada.month));

    for (final chave in todasChaves) {
      if (_diasFalta.contains(chave)) {
        negativos += _metaDiariaMinutos;
        continue;
      }
      if (_recessoAtivoNaChave(chave)) {
        negativos += _debitoRecesso(chave);
        continue;
      }
      if (_registros.containsKey(chave)) {
        final trabalhado = _calcularMinutosLiquidos(chave, _registros[chave]!);
        if (trabalhado > 0) {
          final diff = trabalhado - _metaDiariaMinutos;
          if (diff > 0) {
            positivos += diff;
          } else if (diff < 0) {
            negativos += diff.abs();
          }
        }
      }
    }

    return {
      'positivos': positivos,
      'negativos': negativos,
      'liquido': positivos - negativos,
    };
  }

  // --- AGENDAMENTO DE ALARMES DE LEMBRETE ---
  // Os lembretes tocam só de segunda a sexta: um agendamento semanal por dia útil.
  // IDs: entrada 1011..1015 e saída 1021..1025 (o último dígito é o dia da semana, 1 = segunda).
  // 101 e 102 eram os alarmes diários das versões antigas e também são cancelados.
  static const List<int> _idsAlarmesAntigos = [101, 102];

  Future<void> _cancelarAlarmes() async {
    for (final id in _idsAlarmesAntigos) {
      await notificacoesPlugin.cancel(id);
    }
    for (int dia = DateTime.monday; dia <= DateTime.friday; dia++) {
      await notificacoesPlugin.cancel(1010 + dia);
      await notificacoesPlugin.cancel(1020 + dia);
    }
  }

  Future<void> _sincronizarAlarmes({bool pedirPermissoes = true}) async {
    if (pedirPermissoes) {
      final androidImpl = notificacoesPlugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
      await androidImpl?.requestExactAlarmsPermission();
    }

    await _cancelarAlarmes();

    const androidDetails = AndroidNotificationDetails(
      'canal_alarme_ponto_tdah',
      'Lembretes de Ponto (TDAH)',
      channelDescription: 'Alarmes de segunda a sexta para não esquecer de lançar e salvar o ponto',
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
      fullScreenIntent: true,
    );
    const details = NotificationDetails(android: androidDetails);

    for (int dia = DateTime.monday; dia <= DateTime.friday; dia++) {
      if (_alarmeEntradaAtivo) {
        await notificacoesPlugin.zonedSchedule(
          1010 + dia,
          '⏰ Hora de lançar a ENTRADA!',
          'Abra o Ponto Fácil TDAH e registre o início do seu turno.',
          _proximaOcorrencia(_horaAlarmeEntrada, dia),
          details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
      if (_alarmeSaidaAtivo) {
        await notificacoesPlugin.zonedSchedule(
          1020 + dia,
          '⏰ Hora de lançar a SAÍDA e SALVAR o dia!',
          'Registre sua saída e toque em Salvar Lançamento do Dia.',
          _proximaOcorrencia(_horaAlarmeSaida, dia),
          details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
    }
  }

  // Próxima vez que o horário hh:mm cai no dia da semana pedido (1 = segunda ... 7 = domingo).
  tz.TZDateTime _proximaOcorrencia(String hhmm, int diaDaSemana) {
    final partes = hhmm.split(':');
    final h = int.tryParse(partes[0]) ?? 8;
    final m = int.tryParse(partes.length > 1 ? partes[1] : '') ?? 0;
    final agora = tz.TZDateTime.now(tz.local);
    var agendada = tz.TZDateTime(tz.local, agora.year, agora.month, agora.day, h, m);
    while (agendada.weekday != diaDaSemana || agendada.isBefore(agora)) {
      agendada = tz.TZDateTime(
          tz.local, agendada.year, agendada.month, agendada.day + 1, h, m);
    }
    return agendada;
  }

  Future<void> _testarAlarmeAgora() async {
    final androidImpl = notificacoesPlugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidImpl?.requestNotificationsPermission();

    const androidDetails = AndroidNotificationDetails(
      'canal_alarme_ponto_tdah',
      'Lembretes de Ponto (TDAH)',
      channelDescription: 'Alarmes de segunda a sexta para não esquecer de lançar e salvar o ponto',
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
    );
    await notificacoesPlugin.show(
      999,
      '🔔 Teste de Lembrete — Ponto Fácil TDAH',
      'Alarme funcionando! Lembre-se de registrar e salvar o ponto do dia.',
      const NotificationDetails(android: androidDetails),
    );
  }

  void _abrirConfiguracaoAlarmes() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            Future<void> escolherHora(bool ehEntrada) async {
              final atual = ehEntrada ? _horaAlarmeEntrada : _horaAlarmeSaida;
              final mins = _paraMinutos(atual) ?? 480;
              final picked = await showTimePicker(
                context: context,
                initialTime: TimeOfDay(hour: mins ~/ 60, minute: mins % 60),
              );
              if (picked != null) {
                final fmt =
                    '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                setModalState(() {
                  if (ehEntrada) {
                    _horaAlarmeEntrada = fmt;
                    _alarmeEntradaAtivo = true;
                  } else {
                    _horaAlarmeSaida = fmt;
                    _alarmeSaidaAtivo = true;
                  }
                });
                setState(() {});
                await _salvarDados();
                await _sincronizarAlarmes();
              }
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Row(
                    children: [
                      Icon(Icons.alarm_on_rounded, color: Color(0xFF00E676), size: 24),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Alarmes de Seg a Sex (Anti-Esquecimento)',
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF242424),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: SwitchListTile(
                      activeColor: const Color(0xFF00E676),
                      title: const Text('Lembrete de Entrada',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: InkWell(
                        onTap: () => escolherHora(true),
                        child: Text(
                          'Horário: $_horaAlarmeEntrada (Toque p/ alterar)',
                          style: const TextStyle(color: Color(0xFF40C4FF), fontSize: 13),
                        ),
                      ),
                      value: _alarmeEntradaAtivo,
                      onChanged: (val) async {
                        setModalState(() => _alarmeEntradaAtivo = val);
                        setState(() {});
                        await _salvarDados();
                        await _sincronizarAlarmes();
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF242424),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: SwitchListTile(
                      activeColor: const Color(0xFF00E676),
                      title: const Text('Lembrete de Saída / Salvar Dia',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: InkWell(
                        onTap: () => escolherHora(false),
                        child: Text(
                          'Horário: $_horaAlarmeSaida (Toque p/ alterar)',
                          style: const TextStyle(color: Color(0xFF40C4FF), fontSize: 13),
                        ),
                      ),
                      value: _alarmeSaidaAtivo,
                      onChanged: (val) async {
                        setModalState(() => _alarmeSaidaAtivo = val);
                        setState(() {});
                        await _salvarDados();
                        await _sincronizarAlarmes();
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.notifications_active_outlined, size: 18),
                          label: const Text('Testar Alarme Agora'),
                          onPressed: _testarAlarmeAgora,
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00E676),
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Concluir', style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // --- DADOS DO COLABORADOR (NOME, MATRÍCULA, FUNÇÃO, SETOR) ---
  void _abrirDadosColaborador({bool gerarPdfAoSalvar = false}) {
    final nomeCtrl = TextEditingController(text: _nomeColaborador);
    final matriculaCtrl = TextEditingController(text: _matriculaColaborador);
    final funcaoCtrl = TextEditingController(text: _funcaoColaborador);
    final setorCtrl = TextEditingController(text: _setorColaborador);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1A1A1A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return Padding(
          padding: EdgeInsets.fromLTRB(
              20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const Row(
                  children: [
                    Icon(Icons.badge_outlined, color: Color(0xFF40C4FF), size: 24),
                    SizedBox(width: 8),
                    Text(
                      'Dados para o Relatório PDF',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _campoTexto(nomeCtrl, 'Nome Completo', Icons.person_outline),
                const SizedBox(height: 10),
                _campoTexto(matriculaCtrl, 'Matrícula', Icons.numbers),
                const SizedBox(height: 10),
                _campoTexto(funcaoCtrl, 'Função / Cargo', Icons.work_outline),
                const SizedBox(height: 10),
                _campoTexto(setorCtrl, 'Setor / Departamento', Icons.apartment_outlined),
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (gerarPdfAoSalvar)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.pop(context);
                            _gerarRelatorioPdf();
                          },
                          child: const Text('Gerar sem preencher'),
                        ),
                      ),
                    if (gerarPdfAoSalvar) const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00E676),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                        ),
                        icon: Icon(gerarPdfAoSalvar ? Icons.picture_as_pdf : Icons.save),
                        label: Text(
                          gerarPdfAoSalvar ? 'Salvar e Gerar PDF' : 'Salvar Dados',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: () async {
                          setState(() {
                            _nomeColaborador = nomeCtrl.text.trim();
                            _matriculaColaborador = matriculaCtrl.text.trim();
                            _funcaoColaborador = funcaoCtrl.text.trim();
                            _setorColaborador = setorCtrl.text.trim();
                          });
                          await _salvarDados();
                          if (!context.mounted) return;
                          Navigator.pop(context);
                          if (gerarPdfAoSalvar) {
                            _gerarRelatorioPdf();
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('✅ Dados do colaborador salvos!'),
                                backgroundColor: Color(0xFF00C853),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _campoTexto(TextEditingController ctrl, String label, IconData icon) {
    return TextField(
      controller: ctrl,
      textCapitalization: TextCapitalization.words,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 20),
        filled: true,
        fillColor: const Color(0xFF252525),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }

  // --- GERAÇÃO DE RELATÓRIO PDF ---
  Future<void> _iniciarFluxoPdf() async {
    if (_nomeColaborador.isEmpty &&
        _matriculaColaborador.isEmpty &&
        _funcaoColaborador.isEmpty &&
        _setorColaborador.isEmpty) {
      _abrirDadosColaborador(gerarPdfAoSalvar: true);
      return;
    }
    await _gerarRelatorioPdf();
  }

  Future<void> _gerarRelatorioPdf() async {
    final resumo = _calcularResumoPeriodo(anual: _visaoAnual);
    final positivos = resumo['positivos']!;
    final negativos = resumo['negativos']!;
    final liquido = resumo['liquido']!;
    final statusFerias = _calcularStatusFeriasCLT();

    final anoStr = _dataSelecionada.year.toString();
    final mesStr = _dataSelecionada.month.toString().padLeft(2, '0');
    final prefixo = _visaoAnual ? '$anoStr-' : '$anoStr-$mesStr-';

    final Set<String> conjuntoChaves = {
      ..._registros.keys.where((k) => k.startsWith(prefixo)),
      ..._diasFalta.where((k) => k.startsWith(prefixo)),
    };

    conjuntoChaves.addAll(
        _chavesRecessoNoPeriodo(_dataSelecionada.year, _visaoAnual ? null : _dataSelecionada.month));

    final List<String> chavesLista = conjuntoChaves.toList()..sort();
    final tituloPeriodo = _visaoAnual ? 'Ano $anoStr' : '$mesStr/$anoStr';
    final agora = DateTime.now();
    final emitidoEm =
        '${agora.day.toString().padLeft(2, '0')}/${agora.month.toString().padLeft(2, '0')}/${agora.year} às ${agora.hour.toString().padLeft(2, '0')}:${agora.minute.toString().padLeft(2, '0')}';

    String textoFeriasPdf = 'Data de contratação não informada';
    if (statusFerias != null) {
      if (statusFerias['futuro'] == true) {
        textoFeriasPdf = 'Admissão em ${statusFerias['contratacaoFmt']}';
      } else {
        textoFeriasPdf =
            'Admissão: ${statusFerias['contratacaoFmt']} | Ciclo ${statusFerias['numeroCicloAtual']} (${statusFerias['avosAtual']}/12 avos • ${_formatarDiasFerias(statusFerias['diasProporcionaisAtual'] as double)} proporcionais)';
      }
    }

    final doc = pw.Document();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (pw.Context context) {
          return [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'RELATÓRIO DE ACOMPANHAMENTO DE PONTO',
                  style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  'Período: $tituloPeriodo',
                  style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
            pw.SizedBox(height: 8),

            // QUADRO EM DESTAQUE: INFORMATIVO SEM VALOR JURÍDICO / ACESSIBILIDADE
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColors.amber50,
                border: pw.Border.all(color: PdfColors.amber800, width: 1.5),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'INFORMATIVO DE ACESSIBILIDADE — SEM VALOR JURÍDICO',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.red900,
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    'Esta marcação não tem valor jurídico e serve apenas para fim de acessibilidade e controle pessoal (TDAH), não substituindo o registro oficial de ponto da empresa.',
                    style: const pw.TextStyle(fontSize: 9, color: PdfColors.black),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),

            // Bloco Dados do Colaborador e Contrato
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Row(
                    children: [
                      pw.Expanded(
                        flex: 3,
                        child: pw.Text(
                          'Nome: ${_nomeColaborador.isEmpty ? "Não informado" : _nomeColaborador}',
                          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
                        ),
                      ),
                      pw.Expanded(
                        flex: 2,
                        child: pw.Text(
                          'Matrícula: ${_matriculaColaborador.isEmpty ? "-" : _matriculaColaborador}',
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 4),
                  pw.Row(
                    children: [
                      pw.Expanded(
                        flex: 3,
                        child: pw.Text(
                          'Função: ${_funcaoColaborador.isEmpty ? "Não informada" : _funcaoColaborador}',
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                      pw.Expanded(
                        flex: 2,
                        child: pw.Text(
                          'Setor: ${_setorColaborador.isEmpty ? "Não informado" : _setorColaborador}',
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Horário Contratual: $_horarioEntradaPadrao às $_horarioSaidaPadrao (Intervalo: $_intervaloInicioPadrao às $_intervaloFimPadrao) | Meta: ${_deMinutosParaTexto(_metaDiariaMinutos)}',
                    style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    'Férias (CLT): $textoFeriasPdf',
                    style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),

            // Quadro Resumo de Positivos, Negativos e Soma para Compensar
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              decoration: pw.BoxDecoration(
                color: PdfColors.grey100,
                border: pw.Border.all(color: PdfColors.grey400),
                borderRadius: pw.BorderRadius.circular(6),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
                children: [
                  pw.Column(
                    children: [
                      pw.Text('HORAS POSITIVAS (+)',
                          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        positivos > 0 ? '+${_deMinutosParaTexto(positivos)}' : '00h 00m',
                        style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.green800),
                      ),
                    ],
                  ),
                  pw.Column(
                    children: [
                      pw.Text('HORAS NEGATIVAS (-)',
                          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        negativos > 0 ? '-${_deMinutosParaTexto(negativos)}' : '00h 00m',
                        style: pw.TextStyle(
                            fontSize: 12,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.red800),
                      ),
                    ],
                  ),
                  pw.Column(
                    children: [
                      pw.Text(
                          liquido < 0 ? 'SOMA PARA COMPENSAR' : 'SALDO FINAL',
                          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        _deMinutosParaTexto(liquido, mostrarSinal: true),
                        style: pw.TextStyle(
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                          color: liquido < 0 ? PdfColors.orange900 : PdfColors.blue900,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),

            // Tabela de Lançamentos
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(
                  fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey800),
              cellStyle: const pw.TextStyle(fontSize: 8.5),
              cellAlignment: pw.Alignment.center,
              headers: [
                'Data',
                'Entrada',
                'Almoço (Auto)',
                'Retorno (Auto)',
                'Saída',
                'Total',
                'Saldo',
                'Situação',
              ],
              data: chavesLista.map((c) {
                final p = c.split('-');
                final dataFmt = '${p[2]}/${p[1]}/${p[0]}';

                if (_recessoAtivoNaChave(c)) {
                  return [
                    dataFmt,
                    '-',
                    '-',
                    '-',
                    '-',
                    '00h 00m',
                    '-${_deMinutosParaTexto(_debitoRecesso(c))}',
                    _nomeRecesso(c),
                  ];
                }
                if (_ehChaveRecessoAnual(c) &&
                    _diasRecessoIsento.contains(c) &&
                    !_registros.containsKey(c)) {
                  return [dataFmt, '-', '-', '-', '-', '00h 00m', '00h 00m', '${_nomeRecesso(c)} (Isento)'];
                }
                if (_diasFalta.contains(c)) {
                  return [
                    dataFmt,
                    '-',
                    '-',
                    '-',
                    '-',
                    '00h 00m',
                    '-${_deMinutosParaTexto(_metaDiariaMinutos)}',
                    'Falta',
                  ];
                }

                final lista = _registros[c] ?? ['', '', '', '', '', ''];
                final almoco = _obterInfoAlmocoAutomatico(c, lista);
                final trab = _calcularMinutosLiquidos(c, lista);
                final diff = trab > 0 ? (trab - _metaDiariaMinutos) : 0;
                final salvoInfo = _diasSalvos.containsKey(c) ? 'Salvo' : 'Não salvo';
                final extraStr = (lista[2].isNotEmpty && lista[3].isNotEmpty)
                    ? ' (+${lista[2]}-${lista[3]})'
                    : '';

                return [
                  dataFmt,
                  lista[0].isEmpty ? '-' : lista[0],
                  almoco['ativo'] == true ? almoco['saida'] : '-',
                  almoco['ativo'] == true ? almoco['retorno'] : '-',
                  (lista[1].isEmpty ? '-' : lista[1]) + extraStr,
                  _deMinutosParaTexto(trab),
                  trab == 0 ? '-' : _deMinutosParaTexto(diff, mostrarSinal: true),
                  salvoInfo,
                ];
              }).toList(),
            ),
            pw.SizedBox(height: 12),
            pw.Text(
              'Emitido em $emitidoEm • Documento gerado para acessibilidade e organização pessoal, sem validade jurídica.',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
          ];
        },
      ),
    );

    final bytes = await doc.save();
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'Relatorio_Ponto_${tituloPeriodo.replaceAll('/', '-')}.pdf',
    );
  }

  void _mudarDia(int dias) {
    setState(() {
      _dataSelecionada = _dataSelecionada.add(Duration(days: dias));
      _verificarTurnoExtraNaData();
    });
  }

  String _formatarDataTopo(DateTime data) {
    const dias = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];
    final hoje = DateTime.now();
    final ehHoje = data.year == hoje.year && data.month == hoje.month && data.day == hoje.day;
    final prefixo = ehHoje ? 'HOJE • ' : '';
    return '$prefixo${dias[data.weekday - 1]}, ${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}/${data.year}';
  }

  void _alternarMetaDiaria() {
    setState(() {
      if (_metaDiariaMinutos == 510) {
        _metaDiariaMinutos = 480; // 08h 00m
      } else if (_metaDiariaMinutos == 480) {
        _metaDiariaMinutos = 528; // 08h 48m
      } else if (_metaDiariaMinutos == 528) {
        _metaDiariaMinutos = 360; // 06h 00m
      } else {
        _metaDiariaMinutos = 510; // 08h 30m
      }
    });
    _salvarDados();
  }

  void _abrirSeletorRapido(int indice, String titulo, bool bloqueadoParaEdicao) {
    if (bloqueadoParaEdicao) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🔒 Lançamento salvo! Toque em "Editar Lançamento" para alterar.'),
          backgroundColor: Color(0xFF37474F),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    final marcacoes = _obterMarcacoesDoDia(_dataSelecionada);
    String valorAtual = marcacoes[indice];

    if (valorAtual.isEmpty) {
      final agora = DateTime.now();
      valorAtual =
          '${agora.hour.toString().padLeft(2, '0')}:${agora.minute.toString().padLeft(2, '0')}';
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            void aplicarHorario(String novo) {
              setModalState(() => valorAtual = novo);
              _atualizarMarcacao(indice, novo);
            }

            void somarMinutos(int delta) {
              final mins = _paraMinutos(valorAtual) ?? 480;
              int ajustado = (mins + delta) % (24 * 60);
              if (ajustado < 0) ajustado += 24 * 60;
              aplicarHorario(_minutosParaHora(ajustado));
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    titulo.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 14,
                      letterSpacing: 1.2,
                      color: Colors.white70,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    valorAtual,
                    style: const TextStyle(
                      fontSize: 54,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF00E676),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _botaoAjuste('-15m', () => somarMinutos(-15)),
                      _botaoAjuste('-5m', () => somarMinutos(-5)),
                      _botaoAjuste('+5m', () => somarMinutos(5)),
                      _botaoAjuste('+15m', () => somarMinutos(15)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.access_time, size: 16, color: Colors.black),
                        label: const Text('Agora',
                            style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                        backgroundColor: const Color(0xFF40C4FF),
                        onPressed: () {
                          final now = DateTime.now();
                          aplicarHorario(
                              '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}');
                        },
                      ),
                      ...{
                        _horarioEntradaPadrao,
                        _horarioSaidaPadrao,
                        '07:30',
                        '08:00',
                        '08:30',
                        '17:00',
                        '17:30',
                        '18:00',
                        '18:18',
                      }.map(
                        (hora) => ActionChip(
                          label: Text(hora, style: const TextStyle(fontWeight: FontWeight.bold)),
                          backgroundColor: const Color(0xFF2C2C2C),
                          onPressed: () => aplicarHorario(hora),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.dialpad, size: 18),
                          label: const Text('Relógio'),
                          onPressed: () async {
                            final mins = _paraMinutos(valorAtual) ?? 480;
                            final picked = await showTimePicker(
                              context: context,
                              initialTime: TimeOfDay(hour: mins ~/ 60, minute: mins % 60),
                            );
                            if (picked != null) {
                              aplicarHorario(
                                  '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}');
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Apagar marcação',
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                        onPressed: () {
                          _atualizarMarcacao(indice, '');
                          Navigator.pop(context);
                        },
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF00E676),
                            foregroundColor: Colors.black,
                          ),
                          onPressed: () => Navigator.pop(context),
                          child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _abrirExtratoPeriodo() {
    final resumo = _calcularResumoPeriodo(anual: _visaoAnual);
    final positivos = resumo['positivos']!;
    final negativos = resumo['negativos']!;
    final liquido = resumo['liquido']!;

    final anoStr = _dataSelecionada.year.toString();
    final prefixo = _visaoAnual
        ? '$anoStr-'
        : '$anoStr-${_dataSelecionada.month.toString().padLeft(2, '0')}-';

    final Set<String> conjuntoChaves = {
      ..._registros.keys.where((k) => k.startsWith(prefixo)),
      ..._diasFalta.where((k) => k.startsWith(prefixo)),
    };

    conjuntoChaves.addAll(
        _chavesRecessoNoPeriodo(_dataSelecionada.year, _visaoAnual ? null : _dataSelecionada.month));

    final List<String> chavesLista = conjuntoChaves.toList()..sort();
    final tituloPeriodo = _visaoAnual
        ? 'Extrato Anual $anoStr'
        : 'Extrato ${_dataSelecionada.month.toString().padLeft(2, '0')}/$anoStr';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181818),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.82,
          minChildSize: 0.5,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          tituloPeriodo,
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.picture_as_pdf, size: 18, color: Colors.redAccent),
                        label: const Text('PDF', style: TextStyle(color: Colors.redAccent)),
                        onPressed: () {
                          Navigator.pop(context);
                          _iniciarFluxoPdf();
                        },
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Copiar'),
                        onPressed: () {
                          final buffer = StringBuffer();
                          buffer.writeln('📊 *Espelho de Ponto — $tituloPeriodo*');
                          if (_nomeColaborador.isNotEmpty) {
                            buffer.writeln('👤 $_nomeColaborador (Mat: $_matriculaColaborador)');
                          }
                          buffer.writeln(
                              '✅ Positivos: ${_deMinutosParaTexto(positivos, mostrarSinal: true)}');
                          buffer.writeln(
                              '🔻 Negativos: -${_deMinutosParaTexto(negativos)}');
                          buffer.writeln(
                              '⚖️ Soma para Compensar: ${_deMinutosParaTexto(liquido, mostrarSinal: true)}');
                          buffer.writeln(
                              '_Informativo de acessibilidade sem valor jurídico._');
                          buffer.writeln('---');
                          for (final c in chavesLista) {
                            final p = c.split('-');
                            final dataFmt = '${p[2]}/${p[1]}';
                            if (_recessoAtivoNaChave(c)) {
                              buffer.writeln(
                                  '$dataFmt: ${_nomeRecesso(c)} (-${_deMinutosParaTexto(_debitoRecesso(c))})');
                            } else if (_ehChaveRecessoAnual(c) &&
                                _diasRecessoIsento.contains(c) &&
                                !_registros.containsKey(c)) {
                              buffer.writeln('$dataFmt: ${_nomeRecesso(c)} (Isento)');
                            } else if (_diasFalta.contains(c)) {
                              buffer.writeln(
                                  '$dataFmt: Falta (-${_deMinutosParaTexto(_metaDiariaMinutos)})');
                            } else if (_registros.containsKey(c)) {
                              final lista = _registros[c]!;
                              final trab = _calcularMinutosLiquidos(c, lista);
                              if (trab > 0) {
                                final diff = trab - _metaDiariaMinutos;
                                final batidas = _obterBatidasCompletas(c, lista)
                                    .map((e) => e.replaceAll(' (Auto)', ''))
                                    .join(' | ');
                                buffer.writeln(
                                    '$dataFmt [$batidas]: ${_deMinutosParaTexto(trab)} (${_deMinutosParaTexto(diff, mostrarSinal: true)})');
                              }
                            }
                          }
                          Clipboard.setData(ClipboardData(text: buffer.toString()));
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Espelho copiado para o WhatsApp!'),
                              backgroundColor: Color(0xFF00C853),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF222222),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _colunaResumo(
                          'Positivos (+)',
                          positivos > 0 ? '+${_deMinutosParaTexto(positivos)}' : '00h 00m',
                          const Color(0xFF00E676),
                        ),
                        _colunaResumo(
                          'Negativos (-)',
                          negativos > 0 ? '-${_deMinutosParaTexto(negativos)}' : '00h 00m',
                          Colors.redAccent,
                        ),
                        _colunaResumo(
                          liquido < 0 ? 'A Compensar' : 'Saldo Final',
                          _deMinutosParaTexto(liquido, mostrarSinal: true),
                          liquido >= 0 ? const Color(0xFF40C4FF) : Colors.amberAccent,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: chavesLista.isEmpty
                        ? const Center(
                            child: Text(
                              'Nenhum registro lançado neste período.',
                              style: TextStyle(color: Colors.white54),
                            ),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            itemCount: chavesLista.length,
                            separatorBuilder: (_, __) => const Divider(color: Colors.white10),
                            itemBuilder: (context, idx) {
                              final chave = chavesLista[idx];
                              final partes = chave.split('-');
                              final dataFmt = '${partes[2]}/${partes[1]}';
                              final estaSalvo = _diasSalvos.containsKey(chave);

                              void irParaData() {
                                setState(() {
                                  _dataSelecionada = DateTime(
                                    int.parse(partes[0]),
                                    int.parse(partes[1]),
                                    int.parse(partes[2]),
                                  );
                                  _verificarTurnoExtraNaData();
                                });
                                Navigator.pop(context);
                              }

                              if (_recessoAtivoNaChave(chave)) {
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  onTap: irParaData,
                                  title: Text('Dia $dataFmt • ${_nomeRecesso(chave)}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold, color: Colors.amberAccent)),
                                  subtitle: const Text(
                                      'Folga anual contabilizada como negativa p/ compensar',
                                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                                  trailing: Text(
                                    '-${_deMinutosParaTexto(_debitoRecesso(chave))}',
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 15,
                                    ),
                                  ),
                                );
                              }

                              if (_ehChaveRecessoAnual(chave) &&
                                  _diasRecessoIsento.contains(chave) &&
                                  !_registros.containsKey(chave)) {
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  onTap: irParaData,
                                  title: Text('Dia $dataFmt • ${_nomeRecesso(chave)} (Isento)',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold, color: Colors.white60)),
                                  trailing: const Text('00h 00m',
                                      style: TextStyle(color: Colors.white54, fontSize: 14)),
                                );
                              }

                              if (_diasFalta.contains(chave)) {
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  onTap: irParaData,
                                  title: Text(
                                    'Dia $dataFmt • Falta ${estaSalvo ? "(Salvo)" : "(Não salvo)"}',
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  subtitle: const Text('Toque para editar',
                                      style: TextStyle(color: Colors.white54, fontSize: 12)),
                                  trailing: Text(
                                    '-${_deMinutosParaTexto(_metaDiariaMinutos)}',
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 15,
                                    ),
                                  ),
                                );
                              }

                              final lista = _registros[chave] ?? [];
                              final trab = _calcularMinutosLiquidos(chave, lista);
                              final diff = trab > 0 ? (trab - _metaDiariaMinutos) : 0;
                              final batidasFmt = _obterBatidasCompletas(chave, lista).join(' ➔ ');

                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                onTap: irParaData,
                                title: Row(
                                  children: [
                                    Text(
                                      'Dia $dataFmt • ${_deMinutosParaTexto(trab)}',
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: estaSalvo
                                            ? const Color(0xFF00E676).withOpacity(0.18)
                                            : Colors.amberAccent.withOpacity(0.18),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        estaSalvo ? 'Salvo' : 'Editar',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: estaSalvo
                                              ? const Color(0xFF00E676)
                                              : Colors.amberAccent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  batidasFmt,
                                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                                ),
                                trailing: Text(
                                  trab == 0
                                      ? 'Incompleto'
                                      : _deMinutosParaTexto(diff, mostrarSinal: true),
                                  style: TextStyle(
                                    color: trab == 0
                                        ? Colors.amberAccent
                                        : (diff >= 0
                                            ? const Color(0xFF00E676)
                                            : Colors.redAccent),
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _botaoAjuste(String texto, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white12),
        ),
        child: Text(texto, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_carregando) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final chaveHoje = _chaveData(_dataSelecionada);
    final ehDataRecesso = _ehDataRecessoAnual(_dataSelecionada);
    final recessoAtivoHoje = _recessoAtivoNaChave(chaveHoje);
    final recessoIsentoHoje = ehDataRecesso && _diasRecessoIsento.contains(chaveHoje);
    final diaMarcadoFalta = _diasFalta.contains(chaveHoje);
    final almocoDesativadoHoje = _diasSemAlmoco.contains(chaveHoje);
    final diaEstaSalvo = _diasSalvos.containsKey(chaveHoje);
    final horaSalvamento = _diasSalvos[chaveHoje] ?? '';

    final marcacoes = _obterMarcacoesDoDia(_dataSelecionada);
    final almocoInfo = _obterInfoAlmocoAutomatico(chaveHoje, marcacoes);
    final almocoAtivo = almocoInfo['ativo'] == true;
    final minutosAlmoco = almocoInfo['minutos'] as int;

    final trabalhadoMin = _calcularMinutosLiquidos(chaveHoje, marcacoes);

    final int saldoDiaMin;
    if (diaMarcadoFalta) {
      saldoDiaMin = -_metaDiariaMinutos;
    } else if (recessoAtivoHoje) {
      saldoDiaMin = -_debitoRecesso(chaveHoje);
    } else if (trabalhadoMin > 0) {
      saldoDiaMin = trabalhadoMin - _metaDiariaMinutos;
    } else {
      saldoDiaMin = 0;
    }

    final resumo = _calcularResumoPeriodo(anual: _visaoAnual);
    final positivos = resumo['positivos']!;
    final negativos = resumo['negativos']!;
    final liquido = resumo['liquido']!;

    final statusFerias = _calcularStatusFeriasCLT();

    final temPendencia = !diaMarcadoFalta &&
        !recessoAtivoHoje &&
        ((marcacoes[0].isNotEmpty && marcacoes[1].isEmpty) ||
            (marcacoes[2].isNotEmpty && marcacoes[3].isEmpty));

    final diaVazio = marcacoes[0].isEmpty &&
        marcacoes[1].isEmpty &&
        marcacoes[2].isEmpty &&
        marcacoes[3].isEmpty;

    final podeSalvarHoje = !diaVazio || diaMarcadoFalta;

    final labelPeriodo = _visaoAnual
        ? 'Ano ${_dataSelecionada.year}'
        : '${_dataSelecionada.month.toString().padLeft(2, '0')}/${_dataSelecionada.year}';

    final temAlarmeAtivo = _alarmeEntradaAtivo || _alarmeSaidaAtivo;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 10,
        title: const Text(
          'Ponto TDAH',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Horário de Trabalho, Contratação e Férias (CLT)',
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.beach_access_rounded, color: Color(0xFF00E676), size: 22),
            onPressed: _abrirPainelContratoEFerias,
          ),
          IconButton(
            tooltip: 'Alarmes de Lembrete',
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            padding: EdgeInsets.zero,
            icon: Icon(
              temAlarmeAtivo ? Icons.alarm_on_rounded : Icons.alarm_add_rounded,
              color: temAlarmeAtivo ? const Color(0xFF00E676) : Colors.white70,
              size: 22,
            ),
            onPressed: _abrirConfiguracaoAlarmes,
          ),
          IconButton(
            tooltip: 'Dados (Nome, Matrícula, Função, Setor)',
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.badge_outlined, color: Color(0xFF40C4FF), size: 22),
            onPressed: () => _abrirDadosColaborador(),
          ),
          IconButton(
            tooltip: 'Backup dos Dados',
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.save_alt_rounded, color: Colors.amberAccent, size: 22),
            onPressed: _abrirBackup,
          ),
          IconButton(
            tooltip: 'Gerar Relatório PDF',
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.picture_as_pdf_rounded, color: Colors.redAccent, size: 22),
            onPressed: _iniciarFluxoPdf,
          ),
          TextButton(
            onPressed: _alternarMetaDiaria,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(44, 36),
            ),
            child: Text(
              _deMinutosParaTexto(_metaDiariaMinutos),
              style: const TextStyle(
                  color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 11.5),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // BANNER EM DESTAQUE: INFORMATIVO SEM VALOR JURÍDICO / ACESSIBILIDADE
          Container(
            margin: const EdgeInsets.fromLTRB(14, 0, 14, 5),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF2B2110),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amberAccent.withOpacity(0.75), width: 1.1),
            ),
            child: const Row(
              children: [
                Icon(Icons.accessibility_new_rounded, color: Colors.amberAccent, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'INFORMATIVO: Esta marcação não tem valor jurídico e serve apenas para fim de acessibilidade.',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Colors.amberAccent,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // FAIXA RÁPIDA DE FÉRIAS & CONTRATO (1 TOQUE)
          InkWell(
            onTap: _abrirPainelContratoEFerias,
            child: Container(
              margin: const EdgeInsets.fromLTRB(14, 0, 14, 5),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF172420),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF00E676).withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.beach_access_rounded, color: Color(0xFF00E676), size: 17),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      statusFerias == null
                          ? 'Configurar Horário de Trabalho e Data de Contratação (Férias CLT)'
                          : (statusFerias['futuro'] == true
                              ? 'Admissão em ${statusFerias['contratacaoFmt']} • Toque p/ ver Férias CLT'
                              : 'Férias CLT: ${statusFerias['avosAtual']}/12 avos (${_formatarDiasFerias(statusFerias['diasProporcionaisAtual'] as double)}) • Faltam ${statusFerias['diasRestantesAqAtual']}d'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 16, color: Color(0xFF00E676)),
                ],
              ),
            ),
          ),

          // Seletor de Data
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E1E),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left, size: 26),
                  constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
                  padding: EdgeInsets.zero,
                  onPressed: () => _mudarDia(-1),
                ),
                GestureDetector(
                  onTap: () async {
                    final escolhida = await showDatePicker(
                      context: context,
                      initialDate: _dataSelecionada,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2035),
                    );
                    if (escolhida != null) {
                      setState(() {
                        _dataSelecionada = escolhida;
                        _verificarTurnoExtraNaData();
                      });
                    }
                  },
                  child: Text(
                    _formatarDataTopo(_dataSelecionada),
                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right, size: 26),
                  constraints: const BoxConstraints(minHeight: 36, minWidth: 36),
                  padding: EdgeInsets.zero,
                  onPressed: () => _mudarDia(1),
                ),
              ],
            ),
          ),

          // Card Principal do Dia
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1F2937), Color(0xFF111827)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: diaEstaSalvo
                    ? const Color(0xFF00E676)
                    : (recessoAtivoHoje
                        ? Colors.amberAccent
                        : (diaMarcadoFalta
                            ? Colors.redAccent
                            : (temPendencia ? Colors.amberAccent : Colors.white12))),
                width: diaEstaSalvo ? 1.5 : 1,
              ),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      recessoAtivoHoje
                          ? '${_nomeRecesso(chaveHoje).toUpperCase()} • A COMPENSAR'
                          : (diaMarcadoFalta
                              ? 'DIA MARCADO A COMPENSAR'
                              : 'TOTAL TRABALHADO NO DIA'),
                      style: TextStyle(
                        fontSize: 10.5,
                        letterSpacing: 1.0,
                        color: recessoAtivoHoje
                            ? Colors.amberAccent
                            : (diaMarcadoFalta ? Colors.redAccent : Colors.white60),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (diaEstaSalvo) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFF00E676).withOpacity(0.2),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'SALVO $horaSalvamento',
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF00E676),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  (recessoAtivoHoje || diaMarcadoFalta)
                      ? '00h 00m'
                      : _deMinutosParaTexto(trabalhadoMin),
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w900,
                    color: (recessoAtivoHoje || diaMarcadoFalta) ? Colors.white38 : Colors.white,
                  ),
                ),
                if (temPendencia)
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Text(
                      '⚠️ Preencha a Saída para fechar o cálculo',
                      style: TextStyle(color: Colors.amberAccent, fontSize: 11),
                    ),
                  ),
                const Divider(height: 14, color: Colors.white12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _miniIndicador(
                      'Saldo do Dia',
                      (trabalhadoMin == 0 && !diaMarcadoFalta && !recessoAtivoHoje)
                          ? '00h 00m'
                          : _deMinutosParaTexto(saldoDiaMin, mostrarSinal: true),
                      saldoDiaMin >= 0 ? const Color(0xFF00E676) : Colors.redAccent,
                    ),
                    InkWell(
                      onTap: _alternarAlmocoNoDia,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Column(
                          children: [
                            const Text(
                              'Acordo Coletivo (Toque)',
                              style: TextStyle(fontSize: 10, color: Colors.white54),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              almocoDesativadoHoje
                                  ? 'Sem Almoço Hoje'
                                  : (almocoAtivo
                                      ? '${almocoInfo['saida']} às ${almocoInfo['retorno']} (-${_deMinutosParaTexto(minutosAlmoco)})'
                                      : '$_intervaloInicioPadrao às $_intervaloFimPadrao (Auto)'),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: almocoDesativadoHoje
                                    ? Colors.white54
                                    : const Color(0xFF40C4FF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Cards Principais (Entrada e Saída) + Botão Salvar / Editar
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              children: [
                Row(
                  children: [
                    Expanded(
                        child: _cardMarcacao(0, 'Entrada', marcacoes[0], true, diaEstaSalvo)),
                    const SizedBox(width: 10),
                    Expanded(
                        child: _cardMarcacao(1, 'Saída', marcacoes[1], false, diaEstaSalvo)),
                  ],
                ),

                // Botão de 1 toque para preencher com o Horário de Trabalho Contratual
                if (diaVazio && !diaEstaSalvo && !diaMarcadoFalta) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF40C4FF),
                      side: BorderSide(color: const Color(0xFF40C4FF).withOpacity(0.5)),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.bolt_rounded, size: 18),
                    label: Text(
                      'Lançar Meu Horário ($_horarioEntradaPadrao - $_horarioSaidaPadrao)',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                    ),
                    onPressed: _preencherComHorarioPadrao,
                  ),
                ],

                if (almocoAtivo && !diaMarcadoFalta && !recessoAtivoHoje) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A232E),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF40C4FF).withOpacity(0.35)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _etapaLinha('Ent', marcacoes[0], const Color(0xFF00E676)),
                        const Icon(Icons.arrow_forward, size: 13, color: Colors.white38),
                        _etapaLinha('Almoço', almocoInfo['saida'], const Color(0xFF40C4FF)),
                        const Icon(Icons.arrow_forward, size: 13, color: Colors.white38),
                        _etapaLinha('Retorno', almocoInfo['retorno'], const Color(0xFF40C4FF)),
                        const Icon(Icons.arrow_forward, size: 13, color: Colors.white38),
                        _etapaLinha('Saída', marcacoes[1], const Color(0xFFFF5252)),
                      ],
                    ),
                  ),
                ],

                if (_mostrarTurnoExtra) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                          child: _cardMarcacao(
                              2, 'Entrada Extra', marcacoes[2], true, diaEstaSalvo)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _cardMarcacao(
                              3, 'Saída Extra', marcacoes[3], false, diaEstaSalvo)),
                    ],
                  ),
                ],

                // BOTÃO SALVAR LANÇAMENTO DO DIA / EDITAR LANÇAMENTO
                if (podeSalvarHoje) ...[
                  const SizedBox(height: 8),
                  if (!diaEstaSalvo)
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00E676),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.check_circle_rounded, size: 20),
                        label: const Text(
                          'SALVAR LANÇAMENTO DO DIA',
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5),
                        ),
                        onPressed: _confirmarSalvarLancamentoDoDia,
                      ),
                    )
                  else
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF40C4FF),
                          side: const BorderSide(color: Color(0xFF40C4FF)),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.edit_rounded, size: 18),
                        label: Text(
                          'Salvo às $horaSalvamento • EDITAR LANÇAMENTO',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                        ),
                        onPressed: _habilitarEdicaoDoDia,
                      ),
                    ),
                ],

                // Ações secundárias: Turno Extra e Falta / Recesso
                if (!diaEstaSalvo)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (!_mostrarTurnoExtra)
                        TextButton.icon(
                          onPressed: () => setState(() => _mostrarTurnoExtra = true),
                          icon: const Icon(Icons.add_circle_outline, size: 16),
                          label: const Text('Turno Extra', style: TextStyle(fontSize: 12)),
                        )
                      else
                        const SizedBox.shrink(),
                      if (diaVazio && ehDataRecesso)
                        TextButton.icon(
                          onPressed: _alternarIsencaoRecessoAnual,
                          icon: Icon(
                            recessoIsentoHoje ? Icons.restore : Icons.event_available_rounded,
                            size: 16,
                            color: Colors.amberAccent,
                          ),
                          label: Text(
                            recessoIsentoHoje
                                ? 'Reativar Débito (-${_deMinutosParaTexto(_debitoRecesso(chaveHoje))})'
                                : 'Isentar Recesso',
                            style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                          ),
                        )
                      else if (diaVazio)
                        TextButton.icon(
                          onPressed: _alternarDiaFalta,
                          icon: Icon(
                            diaMarcadoFalta ? Icons.check_box : Icons.event_busy_rounded,
                            size: 16,
                            color: Colors.redAccent,
                          ),
                          label: Text(
                            diaMarcadoFalta
                                ? 'Desmarcar Falta'
                                : 'Falta (-${_deMinutosParaTexto(_metaDiariaMinutos)})',
                            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),

          // Rodapé Completo: Positivos (+), Negativos (-) e Soma para Compensar
          Container(
            padding: const EdgeInsets.fromLTRB(14, 7, 14, 9),
            decoration: const BoxDecoration(
              color: Color(0xFF1A1A1A),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: _alternarVisaoPeriodo,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF262626),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.calendar_month, size: 13, color: Color(0xFF40C4FF)),
                            const SizedBox(width: 5),
                            Text(
                              '$labelPeriodo (Alternar)',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF40C4FF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: _abrirExtratoPeriodo,
                      child: const Text(
                        'Extrato & PDF ➔',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                InkWell(
                  onTap: _abrirExtratoPeriodo,
                  child: Row(
                    children: [
                      Expanded(
                        child: _colunaResumo(
                          'POSITIVOS (+)',
                          positivos > 0 ? '+${_deMinutosParaTexto(positivos)}' : '00h 00m',
                          const Color(0xFF00E676),
                        ),
                      ),
                      Container(width: 1, height: 28, color: Colors.white12),
                      Expanded(
                        child: _colunaResumo(
                          'NEGATIVOS (-)',
                          negativos > 0 ? '-${_deMinutosParaTexto(negativos)}' : '00h 00m',
                          Colors.redAccent,
                        ),
                      ),
                      Container(width: 1, height: 28, color: Colors.white12),
                      Expanded(
                        child: _colunaResumo(
                          liquido < 0 ? 'COMPENSAR' : 'SALDO FINAL',
                          _deMinutosParaTexto(liquido, mostrarSinal: true),
                          liquido < 0
                              ? Colors.amberAccent
                              : (liquido > 0 ? const Color(0xFF40C4FF) : Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  liquido < 0
                      ? '⚠️ Falta compensar ${_deMinutosParaTexto(liquido.abs())} ($labelPeriodo • inclui dias de débito)'
                      : (liquido > 0
                          ? '✅ Crédito de ${_deMinutosParaTexto(liquido)} ($labelPeriodo • dias de débito pagos!)'
                          : '⚖️ Banco zerado ($labelPeriodo • dias de débito compensados!)'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: liquido < 0 ? Colors.amberAccent : const Color(0xFF00E676),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _etapaLinha(String label, String hora, Color cor) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 9.5, color: Colors.white54)),
        const SizedBox(height: 1),
        Text(hora, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: cor)),
      ],
    );
  }

  Widget _colunaResumo(String titulo, String valor, Color cor) {
    return Column(
      children: [
        Text(
          titulo,
          style: const TextStyle(fontSize: 9.5, letterSpacing: 0.7, color: Colors.white54),
        ),
        const SizedBox(height: 1),
        Text(
          valor,
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, color: cor),
        ),
      ],
    );
  }

  Widget _miniIndicador(String label, String valor, Color cor) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.white54)),
        const SizedBox(height: 1),
        Text(valor, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: cor)),
      ],
    );
  }

  Widget _cardMarcacao(
      int indice, String titulo, String valor, bool ehEntrada, bool bloqueado) {
    final preenchido = valor.isNotEmpty;
    final corDestaque = ehEntrada ? const Color(0xFF00E676) : const Color(0xFFFF5252);

    return InkWell(
      onTap: () => _abrirSeletorRapido(indice, titulo, bloqueado),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        decoration: BoxDecoration(
          color: bloqueado ? const Color(0xFF191F1C) : const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: preenchido ? corDestaque : Colors.white10,
            width: preenchido ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  bloqueado
                      ? Icons.lock_outline_rounded
                      : (ehEntrada ? Icons.login_rounded : Icons.logout_rounded),
                  size: 16,
                  color: preenchido ? corDestaque : Colors.white38,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    titulo,
                    style: const TextStyle(
                        fontSize: 12.5, color: Colors.white70, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              preenchido ? valor : '--:--',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: preenchido ? Colors.white : Colors.white24,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

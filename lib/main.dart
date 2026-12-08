import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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

  // Datas "YYYY-MM-DD" marcadas manualmente como falta/folga a compensar
  Set<String> _diasFalta = {};

  // Datas "YYYY-MM-DD" onde o usuário desativou manualmente o almoço automático
  Set<String> _diasSemAlmoco = {};

  // Datas "YYYY-MM-DD" de 24/12 ou 31/12 isentas da cobrança anual
  Set<String> _diasRecessoIsento = {};

  // Meta diária em minutos (480 = 08:00 | 528 = 08:48 | 360 = 06:00)
  int _metaDiariaMinutos = 480;

  // true = Banco acumulado do Ano (inclui 24/12 e 31/12) | false = Apenas Mês atual
  bool _visaoAnual = true;

  bool _mostrarTurnoExtra = false;
  bool _carregando = true;

  // Janela fixa do Acordo Coletivo: 12:00 (720m) às 13:30 (810m) = 90m
  static const int _inicioAlmocoMin = 12 * 60; // 12:00
  static const int _fimAlmocoMin = 13 * 60 + 30; // 13:30

  @override
  void initState() {
    super.initState();
    _carregarDados();
  }

  Future<void> _carregarDados() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString('registros_ponto_v1');
    final faltasLista = prefs.getStringList('dias_falta_v1');
    final semAlmocoLista = prefs.getStringList('dias_sem_almoco_v1');
    final recessoIsentoLista = prefs.getStringList('dias_recesso_isento_v1');
    final metaSalva = prefs.getInt('meta_diaria_minutos');
    final visaoAnualSalva = prefs.getBool('visao_anual_v1');

    if (jsonString != null) {
      final Map<String, dynamic> decodificado = jsonDecode(jsonString);
      _registros = decodificado.map(
        (key, value) => MapEntry(key, List<String>.from(value)),
      );
    }

    if (faltasLista != null) {
      _diasFalta = faltasLista.toSet();
    }

    if (semAlmocoLista != null) {
      _diasSemAlmoco = semAlmocoLista.toSet();
    }

    if (recessoIsentoLista != null) {
      _diasRecessoIsento = recessoIsentoLista.toSet();
    }

    if (metaSalva != null) {
      _metaDiariaMinutos = metaSalva;
    }

    if (visaoAnualSalva != null) {
      _visaoAnual = visaoAnualSalva;
    }

    setState(() {
      _carregando = false;
      _verificarTurnoExtraNaData();
    });
  }

  Future<void> _salvarDados() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('registros_ponto_v1', jsonEncode(_registros));
    await prefs.setStringList('dias_falta_v1', _diasFalta.toList());
    await prefs.setStringList('dias_sem_almoco_v1', _diasSemAlmoco.toList());
    await prefs.setStringList('dias_recesso_isento_v1', _diasRecessoIsento.toList());
    await prefs.setInt('meta_diaria_minutos', _metaDiariaMinutos);
    await prefs.setBool('visao_anual_v1', _visaoAnual);
  }

  String _chaveData(DateTime data) {
    final y = data.year.toString();
    final m = data.month.toString().padLeft(2, '0');
    final d = data.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  // Verifica se é 24/12 ou 31/12 de qualquer ano
  bool _ehDataRecessoAnual(DateTime data) {
    return data.month == 12 && (data.day == 24 || data.day == 31);
  }

  bool _ehChaveRecessoAnual(String chave) {
    return chave.endsWith('-12-24') || chave.endsWith('-12-31');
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
      } else {
        _registros[chave] = listaAtual;
        _diasFalta.remove(chave);
      }
    });
    _salvarDados();
  }

  void _alternarDiaFalta() {
    final chave = _chaveData(_dataSelecionada);
    setState(() {
      if (_diasFalta.contains(chave)) {
        _diasFalta.remove(chave);
      } else {
        _registros.remove(chave);
        _diasFalta.add(chave);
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

  // Retorna o intervalo automático (12:00 às 13:30) aplicável ao dia
  Map<String, dynamic> _obterInfoAlmocoAutomatico(String chave, List<String> marcacoes) {
    if (_diasSemAlmoco.contains(chave)) {
      return {'ativo': false, 'minutos': 0, 'saida': '', 'retorno': ''};
    }

    final ent = _paraMinutos(marcacoes[0]);
    final sai = _paraMinutos(marcacoes[1]);

    if (ent == null || sai == null) {
      return {'ativo': false, 'minutos': 0, 'saida': '12:00', 'retorno': '13:30'};
    }

    final int saiAjustada = sai < ent ? sai + 24 * 60 : sai;
    final int inicioSobreposicao = ent > _inicioAlmocoMin ? ent : _inicioAlmocoMin;
    final int fimSobreposicao = saiAjustada < _fimAlmocoMin ? saiAjustada : _fimAlmocoMin;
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

  int _calcularMinutosLiquidos(String chave, List<String> marcacoes) {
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

  // Calcula Positivos (+), Negativos (-) e Soma para Compensar (Anual ou Mensal)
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

    // Todo ano 24/12 e 31/12 já entram automaticamente como débito para compensar
    if (anual || _dataSelecionada.month == 12) {
      todasChaves.add('$anoStr-12-24');
      todasChaves.add('$anoStr-12-31');
    }

    for (final chave in todasChaves) {
      if (_diasFalta.contains(chave) || _recessoAtivoNaChave(chave)) {
        negativos += _metaDiariaMinutos;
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
      if (_metaDiariaMinutos == 480) {
        _metaDiariaMinutos = 528; // 08h 48m
      } else if (_metaDiariaMinutos == 528) {
        _metaDiariaMinutos = 360; // 06h 00m
      } else {
        _metaDiariaMinutos = 480; // 08h 00m
      }
    });
    _salvarDados();
  }

  void _abrirSeletorRapido(int indice, String titulo) {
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
                      ...['07:30', '08:00', '08:30', '17:00', '17:30', '18:00', '18:18'].map(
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

    if (_visaoAnual || _dataSelecionada.month == 12) {
      conjuntoChaves.add('$anoStr-12-24');
      conjuntoChaves.add('$anoStr-12-31');
    }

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
          initialChildSize: 0.80,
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
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        tituloPeriodo,
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Copiar'),
                        onPressed: () {
                          final buffer = StringBuffer();
                          buffer.writeln('📊 *Espelho de Ponto — $tituloPeriodo*');
                          buffer.writeln(
                              '✅ Positivos: ${_deMinutosParaTexto(positivos, mostrarSinal: true)}');
                          buffer.writeln(
                              '🔻 Negativos: -${_deMinutosParaTexto(negativos)}');
                          buffer.writeln(
                              '⚖️ Soma para Compensar: ${_deMinutosParaTexto(liquido, mostrarSinal: true)}');
                          buffer.writeln('---');
                          for (final c in chavesLista) {
                            final p = c.split('-');
                            final dataFmt = '${p[2]}/${p[1]}';
                            if (_recessoAtivoNaChave(c)) {
                              buffer.writeln(
                                  '$dataFmt: Recesso Anual (-${_deMinutosParaTexto(_metaDiariaMinutos)})');
                            } else if (_ehChaveRecessoAnual(c) &&
                                _diasRecessoIsento.contains(c) &&
                                !_registros.containsKey(c)) {
                              buffer.writeln('$dataFmt: Recesso Anual (Isento)');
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
                              content: Text('Espelho copiado com recessos e almoço incluídos!'),
                              backgroundColor: Color(0xFF00C853),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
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
                  const SizedBox(height: 14),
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
                                  title: Text('Dia $dataFmt • Recesso Anual ($dataFmt)',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold, color: Colors.amberAccent)),
                                  subtitle: const Text(
                                      'Folga anual já contabilizada como negativa p/ compensar',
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

                              if (_ehChaveRecessoAnual(chave) &&
                                  _diasRecessoIsento.contains(chave) &&
                                  !_registros.containsKey(chave)) {
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  onTap: irParaData,
                                  title: Text('Dia $dataFmt • Recesso Anual (Isento)',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold, color: Colors.white60)),
                                  subtitle: const Text('Desconto desativado manualmente',
                                      style: TextStyle(color: Colors.white38, fontSize: 12)),
                                  trailing: const Text(
                                    '00h 00m',
                                    style: TextStyle(color: Colors.white54, fontSize: 14),
                                  ),
                                );
                              }

                              if (_diasFalta.contains(chave)) {
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  onTap: irParaData,
                                  title: Text('Dia $dataFmt • Falta / A Compensar',
                                      style: const TextStyle(fontWeight: FontWeight.bold)),
                                  subtitle: const Text('Jornada integral em débito',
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
                                title: Text(
                                  'Dia $dataFmt • Total: ${_deMinutosParaTexto(trab)}',
                                  style: const TextStyle(fontWeight: FontWeight.bold),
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

    final marcacoes = _obterMarcacoesDoDia(_dataSelecionada);
    final almocoInfo = _obterInfoAlmocoAutomatico(chaveHoje, marcacoes);
    final almocoAtivo = almocoInfo['ativo'] == true;
    final minutosAlmoco = almocoInfo['minutos'] as int;

    final trabalhadoMin = _calcularMinutosLiquidos(chaveHoje, marcacoes);

    final int saldoDiaMin;
    if (recessoAtivoHoje || diaMarcadoFalta) {
      saldoDiaMin = -_metaDiariaMinutos;
    } else if (trabalhadoMin > 0) {
      saldoDiaMin = trabalhadoMin - _metaDiariaMinutos;
    } else {
      saldoDiaMin = 0;
    }

    final resumo = _calcularResumoPeriodo(anual: _visaoAnual);
    final positivos = resumo['positivos']!;
    final negativos = resumo['negativos']!;
    final liquido = resumo['liquido']!;

    final temPendencia = !diaMarcadoFalta &&
        !recessoAtivoHoje &&
        ((marcacoes[0].isNotEmpty && marcacoes[1].isEmpty) ||
            (marcacoes[2].isNotEmpty && marcacoes[3].isEmpty));

    final diaVazio = marcacoes[0].isEmpty &&
        marcacoes[1].isEmpty &&
        marcacoes[2].isEmpty &&
        marcacoes[3].isEmpty;

    final labelPeriodo = _visaoAnual
        ? 'Ano ${_dataSelecionada.year}'
        : '${_dataSelecionada.month.toString().padLeft(2, '0')}/${_dataSelecionada.year}';

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Ponto Fácil TDAH', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            tooltip: 'Extrato',
            icon: const Icon(Icons.receipt_long_rounded, color: Color(0xFF40C4FF)),
            onPressed: _abrirExtratoPeriodo,
          ),
          TextButton.icon(
            onPressed: _alternarMetaDiaria,
            icon: const Icon(Icons.tune, size: 18, color: Colors.amberAccent),
            label: Text(
              _deMinutosParaTexto(_metaDiariaMinutos),
              style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Seletor de Data
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E1E),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left, size: 30),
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
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right, size: 30),
                  onPressed: () => _mudarDia(1),
                ),
              ],
            ),
          ),

          // Card Principal do Dia
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1F2937), Color(0xFF111827)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: recessoAtivoHoje
                    ? Colors.amberAccent
                    : (diaMarcadoFalta
                        ? Colors.redAccent
                        : (temPendencia ? Colors.amberAccent : Colors.white12)),
              ),
            ),
            child: Column(
              children: [
                Text(
                  recessoAtivoHoje
                      ? 'RECESSO ANUAL (${_dataSelecionada.day}/12) • A COMPENSAR'
                      : (diaMarcadoFalta
                          ? 'DIA MARCADO A COMPENSAR'
                          : 'TOTAL TRABALHADO NO DIA'),
                  style: TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.1,
                    color: recessoAtivoHoje
                        ? Colors.amberAccent
                        : (diaMarcadoFalta ? Colors.redAccent : Colors.white60),
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  (recessoAtivoHoje || diaMarcadoFalta)
                      ? '00h 00m'
                      : _deMinutosParaTexto(trabalhadoMin),
                  style: TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    color: (recessoAtivoHoje || diaMarcadoFalta) ? Colors.white38 : Colors.white,
                  ),
                ),
                if (temPendencia)
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Text(
                      '⚠️ Preencha a Saída para calcular o total',
                      style: TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                  ),
                const Divider(height: 18, color: Colors.white12),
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
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Column(
                          children: [
                            const Text(
                              'Acordo Coletivo (Toque)',
                              style: TextStyle(fontSize: 11, color: Colors.white54),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              almocoDesativadoHoje
                                  ? 'Sem Almoço Hoje'
                                  : (almocoAtivo
                                      ? '${almocoInfo['saida']} às ${almocoInfo['retorno']} (-${_deMinutosParaTexto(minutosAlmoco)})'
                                      : '12:00 às 13:30 (Auto)'),
                              style: TextStyle(
                                fontSize: 13,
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

          // Cards Principais (Entrada e Saída) + Linha Automática do Dia
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              children: [
                Row(
                  children: [
                    Expanded(child: _cardMarcacao(0, 'Entrada', marcacoes[0], true)),
                    const SizedBox(width: 12),
                    Expanded(child: _cardMarcacao(1, 'Saída', marcacoes[1], false)),
                  ],
                ),

                if (almocoAtivo && !diaMarcadoFalta && !recessoAtivoHoje) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A232E),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFF40C4FF).withOpacity(0.35)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _etapaLinha('Ent', marcacoes[0], const Color(0xFF00E676)),
                        const Icon(Icons.arrow_forward, size: 14, color: Colors.white38),
                        _etapaLinha('Almoço', almocoInfo['saida'], const Color(0xFF40C4FF)),
                        const Icon(Icons.arrow_forward, size: 14, color: Colors.white38),
                        _etapaLinha('Retorno', almocoInfo['retorno'], const Color(0xFF40C4FF)),
                        const Icon(Icons.arrow_forward, size: 14, color: Colors.white38),
                        _etapaLinha('Saída', marcacoes[1], const Color(0xFFFF5252)),
                      ],
                    ),
                  ),
                ],

                if (_mostrarTurnoExtra) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _cardMarcacao(2, 'Entrada Extra', marcacoes[2], true)),
                      const SizedBox(width: 12),
                      Expanded(child: _cardMarcacao(3, 'Saída Extra', marcacoes[3], false)),
                    ],
                  ),
                ] else ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: () => setState(() => _mostrarTurnoExtra = true),
                        icon: const Icon(Icons.add_circle_outline, size: 17),
                        label: const Text('Turno Extra', style: TextStyle(fontSize: 13)),
                      ),
                      if (diaVazio && ehDataRecesso)
                        TextButton.icon(
                          onPressed: _alternarIsencaoRecessoAnual,
                          icon: Icon(
                            recessoIsentoHoje ? Icons.restore : Icons.event_available_rounded,
                            size: 17,
                            color: Colors.amberAccent,
                          ),
                          label: Text(
                            recessoIsentoHoje
                                ? 'Reativar Recesso (-${_deMinutosParaTexto(_metaDiariaMinutos)})'
                                : 'Isentar Recesso',
                            style: const TextStyle(color: Colors.amberAccent, fontSize: 13),
                          ),
                        )
                      else if (diaVazio)
                        TextButton.icon(
                          onPressed: _alternarDiaFalta,
                          icon: Icon(
                            diaMarcadoFalta ? Icons.check_box : Icons.event_busy_rounded,
                            size: 17,
                            color: Colors.redAccent,
                          ),
                          label: Text(
                            diaMarcadoFalta
                                ? 'Desmarcar Falta'
                                : 'Falta (-${_deMinutosParaTexto(_metaDiariaMinutos)})',
                            style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),

          // Rodapé Completo: Positivos (+), Negativos (-) e Soma para Compensar
          Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            decoration: const BoxDecoration(
              color: Color(0xFF1A1A1A),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Barra superior do rodapé: alterna Ano (inclui 24/12 e 31/12) vs Mês
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    InkWell(
                      onTap: _alternarVisaoPeriodo,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF262626),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.calendar_month, size: 14, color: Color(0xFF40C4FF)),
                            const SizedBox(width: 6),
                            Text(
                              '$labelPeriodo (Toque p/ alternar)',
                              style: const TextStyle(
                                fontSize: 11,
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
                        'Ver Extrato ➔',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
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
                      Container(width: 1, height: 32, color: Colors.white12),
                      Expanded(
                        child: _colunaResumo(
                          'NEGATIVOS (-)',
                          negativos > 0 ? '-${_deMinutosParaTexto(negativos)}' : '00h 00m',
                          Colors.redAccent,
                        ),
                      ),
                      Container(width: 1, height: 32, color: Colors.white12),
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
                const SizedBox(height: 6),
                Text(
                  liquido < 0
                      ? '⚠️ Falta compensar ${_deMinutosParaTexto(liquido.abs())} ($labelPeriodo • já inclui 24/12 e 31/12)'
                      : (liquido > 0
                          ? '✅ Crédito de ${_deMinutosParaTexto(liquido)} ($labelPeriodo • 24/12 e 31/12 já pagos!)'
                          : '⚖️ Banco zerado ($labelPeriodo • 24/12 e 31/12 compensados!)'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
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
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.white54)),
        const SizedBox(height: 2),
        Text(hora, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cor)),
      ],
    );
  }

  Widget _colunaResumo(String titulo, String valor, Color cor) {
    return Column(
      children: [
        Text(
          titulo,
          style: const TextStyle(fontSize: 10, letterSpacing: 0.8, color: Colors.white54),
        ),
        const SizedBox(height: 2),
        Text(
          valor,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: cor),
        ),
      ],
    );
  }

  Widget _miniIndicador(String label, String valor, Color cor) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.white54)),
        const SizedBox(height: 2),
        Text(valor, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: cor)),
      ],
    );
  }

  Widget _cardMarcacao(int indice, String titulo, String valor, bool ehEntrada) {
    final preenchido = valor.isNotEmpty;
    final corDestaque = ehEntrada ? const Color(0xFF00E676) : const Color(0xFFFF5252);

    return InkWell(
      onTap: () => _abrirSeletorRapido(indice, titulo),
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: preenchido ? corDestaque : Colors.white10,
            width: preenchido ? 1.8 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  ehEntrada ? Icons.login_rounded : Icons.logout_rounded,
                  size: 18,
                  color: preenchido ? corDestaque : Colors.white38,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    titulo,
                    style: const TextStyle(fontSize: 14, color: Colors.white70, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              preenchido ? valor : '--:--',
              style: TextStyle(
                fontSize: 32,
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

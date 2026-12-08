import 'dart:convert';
import 'package:flutter/material.dart';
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
  Map<String, List<String>> _registros = {};
  int _metaDiariaMinutos = 480;
  bool _mostrarTurnoExtra = false;
  bool _carregando = true;

  @override
  void initState() {
    super.initState();
    _carregarDados();
  }

  Future<void> _carregarDados() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString('registros_ponto_v1');
    final metaSalva = prefs.getInt('meta_diaria_minutos');

    if (jsonString != null) {
      final Map<String, dynamic> decodificado = jsonDecode(jsonString);
      _registros = decodificado.map(
        (key, value) => MapEntry(key, List<String>.from(value)),
      );
    }

    if (metaSalva != null) {
      _metaDiariaMinutos = metaSalva;
    }

    setState(() {
      _carregando = false;
      _verificarTurnoExtraNaData();
    });
  }

  Future<void> _salvarDados() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('registros_ponto_v1', jsonEncode(_registros));
    await prefs.setInt('meta_diaria_minutos', _metaDiariaMinutos);
  }

  String _chaveData(DateTime data) {
    final y = data.year.toString();
    final m = data.month.toString().padLeft(2, '0');
    final d = data.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  List<String> _obterMarcacoesDoDia(DateTime data) {
    final chave = _chaveData(data);
    return _registros[chave] ?? ['', '', '', '', '', ''];
  }

  void _verificarTurnoExtraNaData() {
    final lista = _obterMarcacoesDoDia(_dataSelecionada);
    _mostrarTurnoExtra = lista[4].isNotEmpty || lista[5].isNotEmpty;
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
      }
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

  String _deMinutosParaTexto(int totalMinutos, {bool mostrarSinal = false}) {
    final sinal = totalMinutos < 0 ? '-' : (mostrarSinal && totalMinutos > 0 ? '+' : '');
    final absMin = totalMinutos.abs();
    final h = (absMin ~/ 60).toString().padLeft(2, '0');
    final m = (absMin % 60).toString().padLeft(2, '0');
    return '$sinal${h}h ${m}m';
  }

  int _calcularMinutosTrabalhados(List<String> marcacoes) {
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

  int? _calcularMinutosIntervalo(List<String> marcacoes) {
    final sai1 = _paraMinutos(marcacoes[1]);
    final ent2 = _paraMinutos(marcacoes[2]);
    if (sai1 != null && ent2 != null) {
      int diff = ent2 - sai1;
      if (diff < 0) diff += 24 * 60;
      return diff;
    }
    return null;
  }

  int _calcularSaldoMensal() {
    int saldoTotal = 0;
    final prefixoMes =
        '${_dataSelecionada.year}-${_dataSelecionada.month.toString().padLeft(2, '0')}-';

    _registros.forEach((chave, marcacoes) {
      if (chave.startsWith(prefixoMes)) {
        final trabalhado = _calcularMinutosTrabalhados(marcacoes);
        if (trabalhado > 0) {
          saldoTotal += (trabalhado - _metaDiariaMinutos);
        }
      }
    });
    return saldoTotal;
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
    return '$prefixo${dias[data.weekday - 1]}, ${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}';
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
              final h = (ajustado ~/ 60).toString().padLeft(2, '0');
              final m = (ajustado % 60).toString().padLeft(2, '0');
              aplicarHorario('$h:$m');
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
                      ...['08:00', '12:00', '13:00', '17:00', '17:48', '18:00'].map(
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

    final marcacoes = _obterMarcacoesDoDia(_dataSelecionada);
    final trabalhadoMin = _calcularMinutosTrabalhados(marcacoes);
    final intervaloMin = _calcularMinutosIntervalo(marcacoes);
    final saldoDiaMin = trabalhadoMin > 0 ? (trabalhadoMin - _metaDiariaMinutos) : 0;
    final saldoMesMin = _calcularSaldoMensal();

    final temPendencia = (marcacoes[0].isNotEmpty && marcacoes[1].isEmpty) ||
        (marcacoes[2].isNotEmpty && marcacoes[3].isEmpty) ||
        (marcacoes[4].isNotEmpty && marcacoes[5].isEmpty);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Ponto Fácil TDAH', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          TextButton.icon(
            onPressed: () {
              setState(() {
                _metaDiariaMinutos = _metaDiariaMinutos == 480 ? 528 : 480;
              });
              _salvarDados();
            },
            icon: const Icon(Icons.tune, size: 18, color: Colors.amberAccent),
            label: Text(
              'Meta: ${_deMinutosParaTexto(_metaDiariaMinutos)}',
              style: const TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E1E),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left, size: 32),
                  onPressed: () => _mudarDia(-1),
                ),
                GestureDetector(
                  onTap: () async {
                    final escolhida = await showDatePicker(
                      context: context,
                      initialDate: _dataSelecionada,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2030),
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
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right, size: 32),
                  onPressed: () => _mudarDia(1),
                ),
              ],
            ),
          ),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF1F2937), Color(0xFF111827)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: temPendencia ? Colors.amberAccent.withOpacity(0.6) : Colors.white12,
              ),
            ),
            child: Column(
              children: [
                const Text(
                  'TOTAL TRABALHADO NO DIA',
                  style: TextStyle(fontSize: 12, letterSpacing: 1.2, color: Colors.white60),
                ),
                const SizedBox(height: 4),
                Text(
                  _deMinutosParaTexto(trabalhadoMin),
                  style: const TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
                if (temPendencia)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      '⚠️ Falta preencher uma saída para fechar o cálculo',
                      style: TextStyle(color: Colors.amberAccent, fontSize: 12),
                    ),
                  ),
                const Divider(height: 22, color: Colors.white12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _miniIndicador(
                      'Saldo do Dia',
                      trabalhadoMin == 0
                          ? '00h 00m'
                          : _deMinutosParaTexto(saldoDiaMin, mostrarSinal: true),
                      saldoDiaMin >= 0 ? Colors.greenAccent : Colors.redAccent,
                    ),
                    _miniIndicador(
                      'Intervalo',
                      intervaloMin != null ? _deMinutosParaTexto(intervaloMin) : '--:--',
                      (intervaloMin != null && intervaloMin < 60)
                          ? Colors.orangeAccent
                          : Colors.white70,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              children: [
                Row(
                  children: [
                    Expanded(child: _cardMarcacao(0, '1ª Entrada', marcacoes[0], true)),
                    const SizedBox(width: 12),
                    Expanded(child: _cardMarcacao(1, '1ª Saída (Almoço)', marcacoes[1], false)),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _cardMarcacao(2, '2ª Entrada (Volta)', marcacoes[2], true)),
                    const SizedBox(width: 12),
                    Expanded(child: _cardMarcacao(3, '2ª Saída (Fim)', marcacoes[3], false)),
                  ],
                ),
                if (_mostrarTurnoExtra) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: _cardMarcacao(4, 'Entrada Extra', marcacoes[4], true)),
                      const SizedBox(width: 12),
                      Expanded(child: _cardMarcacao(5, 'Saída Extra', marcacoes[5], false)),
                    ],
                  ),
                ] else
                  TextButton.icon(
                    onPressed: () => setState(() => _mostrarTurnoExtra = true),
                    icon: const Icon(Icons.add_circle_outline, size: 18),
                    label: const Text('Adicionar Turno Extra'),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFF1A1A1A),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Saldo Acumulado no Mês:',
                  style: TextStyle(fontSize: 15, color: Colors.white70, fontWeight: FontWeight.w600),
                ),
                Text(
                  _deMinutosParaTexto(saldoMesMin, mostrarSinal: true),
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: saldoMesMin >= 0 ? const Color(0xFF00E676) : Colors.redAccent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miniIndicador(String label, String valor, Color cor) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.white54)),
        const SizedBox(height: 2),
        Text(valor, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: cor)),
      ],
    );
  }

  Widget _cardMarcacao(int indice, String titulo, String valor, bool ehEntrada) {
    final preenchido = valor.isNotEmpty;
    final corDestaque = ehEntrada ? const Color(0xFF00E676) : const Color(0xFFFF5252);

    return InkWell(
      onTap: () => _abrirSeletorRapido(indice, titulo),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: preenchido ? corDestaque.withOpacity(0.5) : Colors.white10,
            width: preenchido ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  ehEntrada ? Icons.login_rounded : Icons.logout_rounded,
                  size: 16,
                  color: preenchido ? corDestaque : Colors.white38,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    titulo,
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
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

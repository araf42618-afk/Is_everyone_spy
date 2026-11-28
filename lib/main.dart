
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';

void main() {
  runApp(const SpyApp());
}

const Color bg = Color(0xFF0B1020);
const Color panel = Color(0xFF171F35);
const Color purple = Color(0xFF8B5CF6);
const Color cyan = Color(0xFF22D3EE);

class SpyApp extends StatelessWidget {
  const SpyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'IS EVERYONE SPY HERE?',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: purple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class Player {
  final String id;
  final String name;
  final bool host;

  const Player(
    this.id,
    this.name, {
    this.host = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'host': host,
      };

  factory Player.fromJson(Map<String, dynamic> json) {
    return Player(
      json['id'].toString(),
      json['name'].toString(),
      host: json['host'] == true,
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final TextEditingController nameCtrl = TextEditingController();
  final TextEditingController ipCtrl = TextEditingController();

  final Random random = Random();

  late final String myId =
      '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(999999)}';

  ServerSocket? server;
  Socket? client;

  StreamSubscription<String>? clientSubscription;

  final Map<String, Socket> peers = {};
  final Map<String, String> votes = {};

  List<Player> players = [];

  Timer? timer;

  String phase = 'home';
  String error = '';
  String hostIp = '';
  String myName = '';

  String role = '';
  String word = '';
  String category = '';

  String spyId = '';
  String spyName = '';
  String resultText = '';

  String accusedName = '';

  bool isHost = false;
  bool busy = false;
  bool hasVoted = false;

  int round = 1;
  int turn = 0;
  int seconds = 45;
  int voteCount = 0;

  final Map<String, List<String>> words = {
    'Places': [
      'Airport',
      'Hospital',
      'School',
      'Beach',
      'Restaurant',
      'Cinema',
      'Library',
      'Bank',
      'Hotel',
      'Shopping Mall',
    ],
    'Food': [
      'Pizza',
      'Burger',
      'Mango',
      'Biryani',
      'Ice Cream',
      'Sandwich',
      'Noodles',
      'Chocolate',
      'Pasta',
      'Cake',
    ],
    'Objects': [
      'Umbrella',
      'Laptop',
      'Camera',
      'Bicycle',
      'Watch',
      'Guitar',
      'Backpack',
      'Keyboard',
      'Telephone',
      'Television',
    ],
    'Animals': [
      'Elephant',
      'Dolphin',
      'Tiger',
      'Penguin',
      'Rabbit',
      'Eagle',
      'Giraffe',
      'Lion',
      'Monkey',
      'Horse',
    ],
  };

  @override
  void dispose() {
    timer?.cancel();
    clientSubscription?.cancel();
    client?.destroy();

    for (final socket in peers.values) {
      socket.destroy();
    }

    server?.close();

    nameCtrl.dispose();
    ipCtrl.dispose();

    super.dispose();
  }

  void showError(String message) {
    if (!mounted) return;

    setState(() {
      error = message;
    });
  }

  void sendJson(Socket socket, Map<String, dynamic> data) {
    socket.write('${jsonEncode(data)}\n');
  }

  // ---------------- CREATE ROOM ----------------

  Future<void> createRoom() async {
    if (busy) return;

    setState(() {
      busy = true;
      error = '';
    });

    try {
      myName = nameCtrl.text.trim().isEmpty
          ? 'Host'
          : nameCtrl.text.trim();

      final newServer = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        4040,
      );

      server = newServer;

      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );

      final addresses = interfaces
          .expand((network) => network.addresses)
          .where((address) {
        final ip = address.address;

        return address.isLoopback ||
            ip.startsWith('192.168.') ||
            ip.startsWith('10.') ||
            RegExp(r'^172\.(1[6-9]|2[0-9]|3[01])\.')
                .hasMatch(ip)
                ? !address.isLoopback
                : false;
      }).map((address) => address.address).toList();

      hostIp = addresses.isEmpty
          ? 'IP unavailable'
          : addresses.first;

      isHost = true;

      players = [
        Player(myId, myName, host: true),
      ];

      phase = 'lobby';

      newServer.listen(handleNewPeer);

      if (mounted) setState(() {});
    } catch (e) {
      showError('Room তৈরি করা যায়নি: $e');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  // ---------------- NEW PLAYER CONNECTION ----------------

  void handleNewPeer(Socket socket) {
    String? peerId;

    socket
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) {
        if (line.trim().isEmpty) return;

        try {
          final data =
              jsonDecode(line) as Map<String, dynamic>;

          if (data['type'] == 'join') {
            if (phase != 'lobby') {
              sendJson(socket, {
                'type': 'error',
                'message': 'Game already started.',
              });

              socket.destroy();
              return;
            }

            final id = data['id'].toString();
            final name = data['name'].toString().trim();

            final duplicate =
                players.any((player) => player.id == id);

            if (players.length >= 12 || duplicate) {
              sendJson(socket, {
                'type': 'error',
                'message': 'Room full or duplicate player.',
              });

              socket.destroy();
              return;
            }

            peerId = id;
            peers[id] = socket;

            players.add(
              Player(
                id,
                name.isEmpty ? 'Player' : name,
              ),
            );

            broadcast();
          } else if (peerId != null) {
            handleAction(peerId!, data);
          }
        } catch (e) {
          // Ignore invalid network messages.
        }
      },
      onDone: () {
        if (peerId != null) {
          removePeer(peerId!);
        }
      },
      onError: (_) {
        if (peerId != null) {
          removePeer(peerId!);
        }
      },
    );
  }

  void removePeer(String id) {
    if (!peers.containsKey(id)) return;

    peers.remove(id);

    players.removeWhere((player) => player.id == id);
    votes.remove(id);

    if (phase == 'voting' &&
        votes.length >= players.length) {
      finishGame();
    } else {
      broadcast();
    }
  }

  // ---------------- JOIN ROOM ----------------

  Future<void> joinRoom() async {
    if (busy) return;

    final ip = ipCtrl.text.trim();

    if (ip.isEmpty) {
      showError('Host IP Address লিখো।');
      return;
    }

    setState(() {
      busy = true;
      error = '';
      phase = 'connecting';
    });

    try {
      myName = nameCtrl.text.trim().isEmpty
          ? 'Player'
          : nameCtrl.text.trim();

      client = await Socket.connect(
        ip,
        4040,
        timeout: const Duration(seconds: 8),
      );

      isHost = false;

      sendJson(client!, {
        'type': 'join',
        'id': myId,
        'name': myName,
      });

      clientSubscription = client!
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          try {
            final data =
                jsonDecode(line) as Map<String, dynamic>;

            if (data['type'] == 'error') {
              showError(data['message'].toString());

              if (mounted) {
                setState(() {
                  phase = 'home';
                });
              }
            } else if (data['type'] == 'state') {
              applyState(data);
            }
          } catch (_) {}
        },
        onDone: () {
          showError('Host connection বিচ্ছিন্ন হয়েছে।');

          if (mounted && phase != 'home') {
            setState(() {
              phase = 'home';
            });
          }
        },
        onError: (_) {
          showError('Network connection error.');
        },
      );
    } catch (e) {
      showError(
        'Connect হয়নি। একই Wi-Fi / Hotspot ব্যবহার করো। $e',
      );

      if (mounted) {
        setState(() {
          phase = 'home';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  // ---------------- ACTION SYSTEM ----------------

  void sendAction(Map<String, dynamic> data) {
    if (isHost) {
      handleAction(myId, data);
    } else {
      try {
        final connection = client;

        if (connection == null) {
          showError('Host-এর সঙ্গে সংযোগ নেই।');
          return;
        }

        sendJson(connection, data);
      } catch (e) {
        showError('Action পাঠানো যায়নি: $e');
      }
    }
  }

  void handleAction(
    String from,
    Map<String, dynamic> data,
  ) {
    if (!isHost) return;

    switch (data['type']) {
      case 'start':
        if (from == myId &&
            phase == 'lobby' &&
            players.length >= 2) {
          startGame();
        }
        break;

      case 'next':
        if (phase == 'playing' &&
            players.isNotEmpty &&
            players[turn % players.length].id == from) {
          turn++;

          if (turn >= players.length) {
            turn = 0;
            round++;

            if (round > 3) {
              timer?.cancel();
              phase = 'voting';
            } else {
              seconds = 45;
              startClock();
            }
          }

          broadcast();
        }
        break;

      case 'vote':
        final target = data['target']?.toString() ?? '';

        final validTarget = players.any(
          (player) => player.id == target,
        );

        final validVoter = players.any(
          (player) => player.id == from,
        );

        if (phase == 'voting' &&
            validVoter &&
            validTarget &&
            target != from &&
            !votes.containsKey(from)) {
          votes[from] = target;

          if (votes.length >= players.length) {
            finishGame();
          } else {
            broadcast();
          }
        }
        break;

      case 'rematch':
        if (from == myId && phase == 'result') {
          resetGame();
          broadcast();
        }
        break;
    }
  }

  // ---------------- START GAME ----------------

  void startGame() {
    if (players.length < 2) return;

    final categories = words.keys.toList();

    category =
        categories[random.nextInt(categories.length)];

    final categoryWords = words[category]!;

    word = categoryWords[
        random.nextInt(categoryWords.length)];

    spyId = players[random.nextInt(players.length)].id;

    round = 1;
    turn = 0;
    seconds = 45;

    votes.clear();

    spyName = '';
    resultText = '';
    accusedName = '';

    phase = 'playing';

    startClock();
    broadcast();
  }

  // ---------------- TIMER ----------------

  void startClock() {
    timer?.cancel();

    timer = Timer.periodic(
      const Duration(seconds: 1),
      (t) {
        if (!isHost || phase != 'playing') {
          t.cancel();
          return;
        }

        if (seconds > 1) {
          seconds--;
        } else {
          seconds = 0;
          phase = 'voting';
          t.cancel();
        }

        broadcast();
      },
    );
  }

  // ---------------- FINISH GAME ----------------

  void finishGame() {
    timer?.cancel();

    final tally = <String, int>{};

    for (final target in votes.values) {
      tally[target] = (tally[target] ?? 0) + 1;
    }

    int highest = 0;

    for (final count in tally.values) {
      if (count > highest) {
        highest = count;
      }
    }

    final leaders = tally.entries
        .where((entry) => entry.value == highest)
        .map((entry) => entry.key)
        .toList();

    final accused = leaders.length == 1
        ? leaders.first
        : '';

    final caught = accused.isNotEmpty &&
        accused == spyId &&
        highest > 0;

    spyName = players
        .where((player) => player.id == spyId)
        .map((player) => player.name)
        .firstOrNull ?? 'Unknown';

    accusedName = players
        .where((player) => player.id == accused)
        .map((player) => player.name)
        .firstOrNull ?? 'No clear winner';

    resultText = caught
        ? 'Excellent! Spy ধরা পড়েছে!'
        : leaders.length > 1
            ? 'ভোট সমান হয়েছে! Spy পালিয়ে গেছে!'
            : 'Spy পালিয়ে গেছে!';

    phase = 'result';

    broadcast();
  }

  // ---------------- RESET GAME ----------------

  void resetGame() {
    timer?.cancel();

    votes.clear();

    round = 1;
    turn = 0;
    seconds = 45;
    voteCount = 0;

    role = '';
    word = '';
    category = '';

    spyId = '';
    spyName = '';
    accusedName = '';
    resultText = '';

    hasVoted = false;

    phase = 'lobby';
  }

  // ---------------- PLAYER STATE ----------------

  Map<String, dynamic> snapshot(String id) {
    final isSpy = id == spyId;

    return {
      'type': 'state',
      'phase': phase,
      'players': players.map((p) => p.toJson()).toList(),
      'round': round,
      'turn': turn,
      'seconds': seconds,
      'voteCount': votes.length,
      'hasVoted': votes.containsKey(id),

      'myRole': phase == 'playing'
          ? (isSpy ? 'Spy' : 'Player')
          : '',

      'word': phase == 'playing' && !isSpy
          ? word
          : '',

      'category': phase == 'playing' && !isSpy
          ? category
          : '',

      'spyName': phase == 'result' ? spyName : '',
      'accusedName':
          phase == 'result' ? accusedName : '',
      'result': resultText,
    };
  }

  // ---------------- BROADCAST ----------------

  void broadcast() {
    if (!isHost) return;

    for (final entry in peers.entries.toList()) {
      try {
        sendJson(
          entry.value,
          snapshot(entry.key),
        );
      } catch (_) {
        // A disconnected player is handled by socket events.
      }
    }

    applyState(snapshot(myId));
  }

  // ---------------- APPLY STATE ----------------

  void applyState(Map<String, dynamic> data) {
    if (!mounted) return;

    setState(() {
      phase = data['phase'] ?? phase;

      players = (data['players'] as List? ?? [])
          .map(
            (e) => Player.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList();

      round = data['round'] ?? round;
      turn = data['turn'] ?? turn;
      seconds = data['seconds'] ?? seconds;

      voteCount = data['voteCount'] ?? voteCount;

      role = data['myRole'] ?? '';
      word = data['word'] ?? '';
      category = data['category'] ?? '';

      spyName = data['spyName'] ?? '';
      accusedName = data['accusedName'] ?? '';
      resultText = data['result'] ?? '';

      hasVoted = data['hasVoted'] ?? false;

      if (phase != 'voting') {
        hasVoted = false;
      }
    });
  }

  // ---------------- LEAVE ROOM ----------------

  Future<void> leaveRoom() async {
    timer?.cancel();

    isHost = false;

    final oldServer = server;
    server = null;

    if (oldServer != null) {
      await oldServer.close();
    }

    await clientSubscription?.cancel();
    clientSubscription = null;

    client?.destroy();
    client = null;

    for (final socket in peers.values.toList()) {
      socket.destroy();
    }

    peers.clear();
    players.clear();
    votes.clear();

    if (!mounted) return;

    setState(() {
      phase = 'home';
      error = '';
      role = '';
      word = '';
      category = '';
      hasVoted = false;
      voteCount = 0;
    });
  }

  // ---------------- UI HELPERS ----------------

  Widget gameButton(
    String label,
    VoidCallback? action, {
    IconData icon = Icons.arrow_forward,
    Color color = purple,
  }) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: color,
          disabledBackgroundColor: color.withAlpha(65),
          padding: const EdgeInsets.symmetric(
            vertical: 16,
            horizontal: 12,
          ),
        ),
        onPressed: action,
        icon: Icon(icon),
        label: Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget gameCard(Widget child) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: purple.withAlpha(90),
        ),
      ),
      child: child,
    );
  }

  Widget sectionTitle(String text) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 25,
        fontWeight: FontWeight.w900,
      ),
    );
  }

  // ---------------- MAIN BUILD ----------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: bg,
        title: const Text(
          'IS EVERYONE SPY HERE?',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
          ),
        ),
        actions: [
          if (phase != 'home')
            IconButton(
              onPressed: leaveRoom,
              icon: const Icon(Icons.exit_to_app),
              tooltip: 'Leave room',
            ),
        ],
      ),
      body: SafeArea(
        child: screen(),
      ),
    );
  }

  Widget screen() {
    switch (phase) {
      case 'home':
        return homeScreen();

      case 'connecting':
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: cyan),
              SizedBox(height: 18),
              Text('Connecting to host...'),
            ],
          ),
        );

      case 'lobby':
        return lobbyScreen();

      case 'playing':
        return playingScreen();

      case 'voting':
        return votingScreen();

      case 'result':
        return resultScreen();

      default:
        return homeScreen();
    }
  }

  // ---------------- HOME SCREEN ----------------

  Widget homeScreen() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.visibility_off,
              color: cyan,
              size: 76,
            ),
            const SizedBox(height: 15),
            const Text(
              'IS EVERYONE\nSPY HERE?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'TRUST NO ONE. FIND THE SPY.',
              style: TextStyle(
                color: cyan,
                letterSpacing: 2,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 28),
            gameCard(
              Column(
                children: [
                  TextField(
                    controller: nameCtrl,
                    maxLength: 16,
                    decoration: const InputDecoration(
                      labelText: 'Your player name',
                      prefixIcon: Icon(Icons.person),
                    ),
                  ),
                  const SizedBox(height: 10),
                  gameButton(
                    busy ? 'PLEASE WAIT' : 'CREATE ROOM',
                    busy ? null : createRoom,
                    icon: Icons.add_circle,
                  ),
                  const SizedBox(height: 18),
                  const Row(
                    children: [
                      Expanded(child: Divider()),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          'OR JOIN ROOM',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ipCtrl,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Host IP Address',
                      hintText: '192.168.43.1',
                      prefixIcon: Icon(Icons.wifi),
                    ),
                  ),
                  const SizedBox(height: 12),
                  gameButton(
                    busy ? 'PLEASE WAIT' : 'JOIN ROOM',
                    busy ? null : joinRoom,
                    icon: Icons.login,
                    color: cyan.withAlpha(210),
                  ),
                ],
              ),
            ),
            if (error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.redAccent,
                  ),
                ),
              ),
            const SizedBox(height: 18),
            const Text(
              '2–12 PLAYERS • LOCAL WI-FI / HOTSPOT',
              style: TextStyle(
                color: Colors.white54,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- LOBBY SCREEN ----------------

  Widget lobbyScreen() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(
          Icons.groups,
          color: cyan,
          size: 58,
        ),
        sectionTitle('ROOM LOBBY'),
        const SizedBox(height: 20),

        if (isHost)
          gameCard(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'HOST IP ADDRESS',
                  style: TextStyle(
                    color: cyan,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                SelectableText(
                  hostIp,
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'সবাই একই Wi-Fi / Hotspot-এ Connect করবে।',
                ),
                const Text(
                  'Port: 4040',
                  style: TextStyle(color: Colors.white54),
                ),
              ],
            ),
          ),

        const SizedBox(height: 16),

        gameCard(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PLAYERS ${players.length}/12',
                style: const TextStyle(
                  color: cyan,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Divider(height: 22),
              ...players.map(
                (player) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: purple,
                    child: Text(
                      player.name.isEmpty
                          ? '?'
                          : player.name[0].toUpperCase(),
                    ),
                  ),
                  title: Text(player.name),
                  trailing: player.host
                      ? const Chip(
                          label: Text('HOST'),
                        )
                      : const Icon(
                          Icons.circle,
                          color: Colors.green,
                          size: 10,
                        ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        if (isHost)
          gameButton(
            'START GAME',
            players.length >= 2
                ? () => sendAction({'type': 'start'})
                : null,
            icon: Icons.play_arrow,
          )
        else
          const Text(
            'Host-এর Game শুরু করার অপেক্ষায়...',
            textAlign: TextAlign.center,
            style: TextStyle(color: cyan),
          ),

        const SizedBox(height: 12),

        const Text(
          'Minimum 2 players required.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54),
        ),
      ],
    );
  }

  // ---------------- PLAYING SCREEN ----------------

  Widget playingScreen() {
    final bool isSpy = role == 'Spy';

    final Player? current = players.isEmpty
        ? null
        : players[turn % players.length];

    final bool myTurn =
        current != null && current.id == myId;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'ROUND $round / 3',
              style: const TextStyle(
                color: cyan,
                fontWeight: FontWeight.bold,
              ),
            ),
            Chip(
              avatar: const Icon(Icons.timer, size: 16),
              label: Text('$seconds sec'),
            ),
          ],
        ),

        const SizedBox(height: 16),

        gameCard(
          Column(
            children: [
              const Text(
                'YOUR SECRET ROLE',
                style: TextStyle(
                  color: Colors.white60,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 12),
              Icon(
                isSpy
                    ? Icons.visibility_off
                    : Icons.visibility,
                size: 58,
                color: isSpy ? Colors.redAccent : cyan,
              ),
              const SizedBox(height: 8),
              Text(
                isSpy
                    ? 'YOU ARE THE SPY!'
                    : 'YOU ARE NOT THE SPY',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: isSpy ? Colors.redAccent : cyan,
                ),
              ),
              const SizedBox(height: 14),

              if (isSpy)
                const Text(
                  'অন্যদের কথা শুনে গোপন শব্দটি অনুমান করো।',
                  textAlign: TextAlign.center,
                )
              else ...[
                Text(
                  'CATEGORY: $category',
                  style: const TextStyle(color: cyan),
                ),
                const SizedBox(height: 8),
                Text(
                  word,
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text('শব্দটি Spy-কে বলবে না!'),
              ],
            ],
          ),
        ),

        const SizedBox(height: 18),

        gameCard(
          Column(
            children: [
              const Text(
                'CURRENT PLAYER TURN',
                style: TextStyle(
                  color: cyan,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              if (current != null)
                Text(
                  current.name,
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                myTurn
                    ? 'IT IS YOUR TURN!'
                    : 'অন্য Player-এর কথা বলার পালা।',
                style: TextStyle(
                  color: myTurn ? cyan : Colors.white70,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),

        gameCard(
          Column(
            children: [
              const Text(
                'PLAYER ORDER',
                style: TextStyle(
                  color: cyan,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              ...players.asMap().entries.map((entry) {
                final player = entry.value;
                final active = entry.key == turn;

                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor:
                        active ? purple : panel,
                    child: Text('${entry.key + 1}'),
                  ),
                  title: Text(player.name),
                  trailing: active
                      ? const Icon(
                          Icons.play_circle_fill,
                          color: cyan,
                        )
                      : null,
                );
              }),
            ],
          ),
        ),

        const SizedBox(height: 18),

        gameButton(
          'NEXT PLAYER',
          myTurn
              ? () => sendAction({'type': 'next'})
              : null,
          icon: Icons.arrow_forward,
        ),

        const SizedBox(height: 10),

        const Text(
          'প্রত্যেক Player নিজের পালায় NEXT চাপবে।',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white54,
            fontSize: 12,
          ),
        ),
      ],
    );
  }

  // ---------------- VOTING SCREEN ----------------

  Widget votingScreen() {
    final candidates = players
        .where((player) => player.id != myId)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(
          Icons.how_to_vote,
          color: cyan,
          size: 65,
        ),
        sectionTitle('VOTING TIME'),
        const SizedBox(height: 12),
        const Text(
          'কে Spy? তোমার সন্দেহ অনুযায়ী একজনকে নির্বাচন করো।',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 20),

        gameCard(
          Column(
            children: [
              const Text(
                'VOTING PROGRESS',
                style: TextStyle(
                  color: cyan,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '$voteCount / ${players.length} VOTES',
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: players.isEmpty
                    ? 0
                    : (voteCount / players.length)
                        .clamp(0.0, 1.0),
                color: cyan,
                backgroundColor: bg,
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        if (hasVoted)
          gameCard(
            const Column(
              children: [
                Icon(
                  Icons.check_circle,
                  color: Colors.green,
                  size: 48,
                ),
                SizedBox(height: 10),
                Text(
                  'YOUR VOTE IS SUBMITTED!',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: cyan,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'অন্যদের ভোট দেওয়ার অপেক্ষা করো।',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          )
        else ...[
          const Text(
            'SELECT A PLAYER',
            style: TextStyle(
              color: cyan,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),

          ...candidates.map(
            (player) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: gameButton(
                player.name,
                () => sendAction({
                  'type': 'vote',
                  'target': player.id,
                }),
                icon: Icons.person_search,
              ),
            ),
          ),
        ],
      ],
    );
  }

  // ---------------- RESULT SCREEN ----------------

  Widget resultScreen() {
    final bool caught = resultText.startsWith('Excellent');

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          children: [
            Icon(
              caught ? Icons.emoji_events : Icons.directions_run,
              size: 85,
              color: caught ? cyan : Colors.orangeAccent,
            ),
            const SizedBox(height: 20),
            sectionTitle('GAME OVER'),
            const SizedBox(height: 20),

            gameCard(
              Column(
                children: [
                  Text(
                    resultText,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.bold,
                      color: caught
                          ? cyan
                          : Colors.orangeAccent,
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'THE SPY WAS',
                    style: TextStyle(
                      color: Colors.white60,
                      letterSpacing: 2,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    spyName,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w900,
                      color: purple,
                    ),
                  ),
                  const Divider(height: 30),
                  const Text(
                    'MOST VOTED PLAYER',
                    style: TextStyle(
                      color: Colors.white60,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    accusedName,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 25),

            if (isHost)
              gameButton(
                'PLAY AGAIN',
                () => sendAction({'type': 'rematch'}),
                icon: Icons.replay,
              )
            else
              const Text(
                'Host-এর Rematch শুরু করার অপেক্ষায়...',
                textAlign: TextAlign.center,
                style: TextStyle(color: cyan),
              ),

            const SizedBox(height: 12),

            gameButton(
              'LEAVE ROOM',
              leaveRoom,
              icon: Icons.exit_to_app,
              color: Colors.redAccent,
            ),
          ],
        ),
      ),
    );
  }
}


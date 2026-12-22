import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_app/data/builtin/llm/on_device_provider.dart";
import "package:entoli_app/data/local/llama_engine.dart";
import "package:entoli_app/data/local/llama_server.dart";
import "package:entoli_app/data/local/local_instance.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/local_model_store.dart";

import "../../fakes.dart" show downloadedAs, testLocalOptions;

/// What the server is asked to do is the part of running a model on the device
/// that can be pinned on a machine with no Android (see `proot_test.dart`).
void main() {
  const binaries = LlamaBinaries(
    server: "/data/app/pkg/lib/arm64/libllama-server.so",
    libDir: "/data/app/pkg/lib/arm64",
  );
  final model = downloadedAs(
    ggufCatalog.first,
    file: "/cache/llm/${ggufCatalog.first.id}/model.gguf",
  );

  LlamaEngine failing([LocalModelStore store = const _AlwaysInstalled()]) =>
      LlamaEngine(
        LlamaRuntime(
          const LlamaBinaries(server: "/bin/false", libDir: "/nonexistent"),
        ),
        store,
      );

  OnDeviceProvider onDevice(LocalModelStore store) => OnDeviceProvider(
    failing(store),
    () => AppSettings(),
    texts: () => const {},
    voices: () => const {},
  );

  ({List<String> command, Map<String, String> environment}) launch({
    String device = noDevice,
    int? contextLength,
    int? threads,
    String? slotSavePath,
    bool fitLayers = false,
  }) => llamaLaunch(
    binaries: binaries,
    model: model,
    load: LocalLoad(
      memory: FixedContextPlan(contextLength ?? model.defaultContext),
      device: device,
      threads: threads,
    ),
    port: 41234,
    apiKey: "abcdef",
    slotSavePath: slotSavePath,
    fitLayers: fitLayers,
  );

  String? valueOf(List<String> command, String flag) {
    for (var i = 0; i < command.length - 1; i++) {
      if (command[i] == flag) return command[i + 1];
    }
    return null;
  }

  test("it is bound to loopback and to a key nobody else was given", () {
    final it = launch();

    expect(valueOf(it.command, "--host"), "127.0.0.1");
    expect(valueOf(it.command, "--port"), "41234");
    // Every app on the device can reach the loopback address, so this is what
    // stops one spending the model's battery.
    expect(valueOf(it.command, "--api-key"), "abcdef");
  });

  test("the model is served under its catalog id, not its file name", () {
    // What the picker offers and what a chat's `meta.json` pins; every model's
    // file is `model.gguf`.
    expect(valueOf(launch().command, "-a"), model.id);
    expect(
      valueOf(launch().command, "-m"),
      "/cache/llm/${model.id}/model.gguf",
    );
  });

  test("one slot and no RAM prompt cache", () {
    final it = launch();

    // The disk cache saves and restores slot 0, so a turn must run there.
    expect(valueOf(it.command, "-np"), "1");
    // Its default is 8 GiB of host memory no budget here counts.
    expect(valueOf(it.command, "--cache-ram"), "0");
  });

  test("the chat template is applied, since that is what tool calls are", () {
    expect(launch().command, contains("--jinja"));
  });

  test("the CPU is asked for by name, since leaving it out means auto", () {
    final cpu = launch();

    // The literal, not the constant: a rename must not change the word
    // llama.cpp takes.
    expect(valueOf(cpu.command, "-dev"), "none");
    // Without a device, asking for layers is only a startup warning.
    expect(cpu.command, isNot(contains("-ngl")));
  });

  test("a named device gets every layer", () {
    final npu = launch(device: "HTP0");

    expect(valueOf(npu.command, "-dev"), "HTP0");
    // A phone has no separate memory pool, so holding layers back on the CPU
    // buys nothing.
    expect(int.parse(valueOf(npu.command, "-ngl")!), greaterThan(100));
  });

  test("a laptop leaves the layers to --fit", () {
    // A discrete GPU smaller than the model fails to load with every layer on
    // it, and an explicit -ngl is what turns fitting off.
    final gpu = launch(device: "Vulkan0", fitLayers: true);

    expect(valueOf(gpu.command, "-dev"), "Vulkan0");
    expect(gpu.command, isNot(contains("-ngl")));
  });

  group("how many cores it runs on", () {
    test("the little cluster is left out of the count", () {
      // ggml's threadpool runs at its slowest thread's pace, so the little
      // cores would hold up the big ones.
      expect(
        bigCoreCount([
          1800000,
          1800000,
          1800000,
          1800000,
          2800000,
          2800000,
          2800000,
          2800000,
        ]),
        4,
      );
      // One prime, three mid, four little: everything above the floor.
      expect(
        bigCoreCount([
          1900000,
          1900000,
          1900000,
          1900000,
          2600000,
          2600000,
          2600000,
          3200000,
        ]),
        4,
      );
    });

    test("cores that are all one tier are all worth running on", () {
      expect(bigCoreCount([2000000, 2000000, 2000000, 2000000]), 4);
      // AMD's preferred-core ranking: one tier, ceilings a few percent apart.
      expect(bigCoreCount([5100000, 5050000, 4950000, 4900000]), 4);
    });

    test("a hyperthread sibling is not a core", () {
      // An i7-1360P: four P-cores with two threads each, then eight E-cores.
      final root = Directory.systemTemp.createTempSync("cpu").path;
      addTearDown(() => Directory(root).deleteSync(recursive: true));
      for (var cpu = 0; cpu < 16; cpu++) {
        final p = cpu < 8;
        File("$root/cpu$cpu/cpufreq/cpuinfo_max_freq")
          ..createSync(recursive: true)
          ..writeAsStringSync(p ? "5000000\n" : "3700000\n");
        File("$root/cpu$cpu/topology/thread_siblings_list")
          ..createSync(recursive: true)
          ..writeAsStringSync(p ? "${cpu & ~1}-${cpu | 1}\n" : "$cpu\n");
      }

      final ceilings = cpuCeilings(root: root, cpus: 16);

      expect(ceilings, hasLength(12));
      // The four P-cores, which is llama.cpp's own answer on x86 Linux.
      expect(bigCoreCount(ceilings), 4);
    });

    test("a kernel that will not say leaves the choice to llama.cpp", () {
      expect(bigCoreCount(const []), isNull);
      expect(launch().command, isNot(contains("-t")));
    });

    test("a count reaches the server", () {
      expect(valueOf(launch(threads: 4).command, "-t"), "4");
    });
  });

  group("persisting the KV cache", () {
    test("a slot path brings quantised KV with it", () {
      final it = launch(slotSavePath: "/cache/entoli/kv-cache");

      expect(valueOf(it.command, "--slot-save-path"), "/cache/entoli/kv-cache");
      // q8_0 halves what a dump costs on disk, and applies only with the cache
      // on.
      expect(valueOf(it.command, "-ctk"), "q8_0");
      expect(valueOf(it.command, "-ctv"), "q8_0");
    });

    test("no slot path is f16 and no save path", () {
      final it = launch();

      expect(it.command, isNot(contains("--slot-save-path")));
      expect(it.command, isNot(contains("-ctk")));
      expect(it.command, isNot(contains("-ctv")));
    });
  });

  test("the context is the model's own until something says otherwise", () {
    // Always passed: llama.cpp's `--fit` treats Linux's free memory as every
    // physical page, so a phone would get a KV cache the size of its RAM.
    expect(valueOf(launch().command, "-c"), "${model.defaultContext}");
    expect(valueOf(launch(contextLength: 16384).command, "-c"), "16384");
  });

  test("both library paths name the native library directory", () {
    final it = launch();

    // The linker's, for libllama and the backends beside it.
    expect(it.environment["LD_LIBRARY_PATH"], binaries.libDir);
    // fastRPC's, for the DSP-side half of the Hexagon backend: the same
    // directory whether or not this build carried one, and a build that grows
    // the NPU should not also have to grow a line here.
    expect(it.environment["ADSP_LIBRARY_PATH"], binaries.libDir);
  });

  group("what the server says it has", () {
    test("an NPU and a GPU are told apart by name", () {
      final devices = parseDevices("""
Available devices:
  HTP0: Hexagon NPU (3584 MiB, 3584 MiB free)
  Vulkan0: Adreno (TM) 750 (11000 MiB, 11000 MiB free)
""");

      expect(devices.map((d) => d.name), ["HTP0", "Vulkan0"]);
      expect(devices.map((d) => d.compute), [
        LocalCompute.npu,
        LocalCompute.gpu,
      ]);
      expect(devices.first.description, "Hexagon NPU");
      expect(devices.first.totalBytes, 3584 * 1024 * 1024);
    });

    test("a phone with no accelerator is an empty list, not a failure", () {
      // The CPU is never listed, so `(none)` means "the CPU" rather than an
      // error.
      expect(parseDevices("Available devices:\n  (none)\n"), isEmpty);
      expect(parseDevices(""), isEmpty);
    });

    test("a line it cannot read is skipped rather than failing the list", () {
      // The format is a `printf` in somebody else's repository; one dropdown
      // entry is at stake.
      final devices = parseDevices("""
Available devices:
  HTP0: Hexagon NPU (3584 MiB, 3584 MiB free)
something else entirely
""");

      expect(devices.map((d) => d.name), ["HTP0"]);
    });

    test("a device that says nothing about its memory still lists", () {
      final devices = parseDevices(
        "Available devices:\n  Vulkan0: Mali-G715\n",
      );

      expect(devices.single.name, "Vulkan0");
      expect(devices.single.description, "Mali-G715");
      expect(devices.single.totalBytes, isNull);
    });
  });

  group("which device a turn ends up on", () {
    const npu = LocalDevice(
      name: "HTP0",
      description: "Hexagon NPU",
      compute: LocalCompute.npu,
    );
    const gpu = LocalDevice(
      name: "Vulkan0",
      description: "Mali-G715",
      compute: LocalCompute.gpu,
    );

    test("auto takes the best accelerator, and the NPU beats the GPU", () {
      // Nobody picked, so a turn gets the fastest accelerator the phone has.
      expect(resolveLocalDevice(null, [gpu, npu]), "HTP0");
      expect(resolveLocalDevice(null, [gpu]), "Vulkan0");
    });

    test("auto on a phone with no accelerator is the CPU", () {
      // `none` is ggml offloading nothing — the CPU — so not picking is never
      // worse.
      expect(resolveLocalDevice(null, const []), noDevice);
    });

    test("the CPU can be chosen even where an accelerator exists", () {
      // Distinct from auto: the sentinel forces the slow path, which is the
      // only reason it is in the picker at all.
      expect(resolveLocalDevice(LocalDevice.cpu, [npu]), noDevice);
    });

    test("a device named outright is passed straight through", () {
      expect(resolveLocalDevice("Vulkan0", [gpu, npu]), "Vulkan0");
    });
  });

  /// A server that cannot come up still takes its place in the pool, so
  /// eviction order is testable without Android.
  group("the pool, over a server that will not start", () {
    Future<void> askFor(LlamaEngine pool, String id, {int maxRunning = 1}) =>
        expectLater(
          pool.serve(id, testLocalOptions(maxRunning: maxRunning)),
          throwsA(isA<LocalLlmFailure>()),
        );

    Future<void> ask(
      LlamaEngine pool,
      LocalModel model, {
      int maxRunning = 1,
    }) => askFor(pool, model.id, maxRunning: maxRunning);

    test("what is waiting on it is told the server's own last words", () async {
      final pool = failing();

      await askFor(pool, model.id);

      // Not a refused localhost connection: only the server's own output says
      // a model is too big to fit.
      expect(pool.running.value.single.failure, isNotEmpty);
      expect(pool.running.value.single.phase, LocalLlmPhase.failed);
      // The failure is kept, so the settings page can draw why.
      expect(pool.running.value.single.modelId, model.id);
    });

    test("asking for a second model past the cap drops the first", () async {
      final pool = failing();

      await askFor(pool, model.id);
      await ask(pool, ggufCatalog[1]);

      expect(pool.running.value.map((each) => each.modelId), [
        ggufCatalog[1].id,
      ]);
    });

    test("raising the cap is what lets both stay", () async {
      final pool = failing();

      await askFor(pool, model.id, maxRunning: 2);
      await ask(pool, ggufCatalog[1], maxRunning: 2);

      expect(pool.running.value.map((each) => each.modelId), [
        model.id,
        ggufCatalog[1].id,
      ]);
    });

    test(
      "the cap is never more than the app allows, whatever it is passed",
      () async {
        final pool = failing();

        for (final each in ggufCatalog) {
          await ask(pool, each, maxRunning: 99);
        }

        expect(pool.running.value.length, maxLocalModelsAllowed);
      },
    );

    test("unloading everything empties the list", () async {
      final pool = failing();
      await askFor(pool, model.id, maxRunning: 2);

      await pool.stopAll();

      expect(pool.running.value, isEmpty);
    });

    test(
      "every downloaded model is offered, not just the loaded one",
      () async {
        final pool = failing();

        // Nothing has been asked for, so nothing is running — yet the picker is
        // full.
        expect(pool.running.value, isEmpty);
        expect(pool.installed, ggufCatalog.map((m) => m.id));
        expect(
          [
            for (final m in onDevice(
              const _AlwaysInstalled(),
            ).offered(ModelCatalog.empty, ModelHost.resolving()))
              m.ref,
          ],
          [
            for (final m in ggufCatalog)
              (providerId: localProviderId, modelId: m.id),
          ],
        );
        // No address of its own: each model is its own process on its own port,
        // and the endpoint's client is what routes between them.
        expect(onDevice(const _AlwaysInstalled()).config.baseUrl, isEmpty);
      },
    );

    test("a model's window is the context this device runs it with", () {
      final first = ggufCatalog.first;
      final provider = onDevice(const _AlwaysInstalled());

      expect(
        provider.modelInfo(first.id)?.context,
        downloadedAs(first).defaultContext,
      );
      expect(
        provider
            .offered(ModelCatalog.empty, ModelHost.resolving())
            .first
            .info
            .context,
        downloadedAs(first).defaultContext,
      );
      expect(provider.modelInfo("not-downloaded"), isNull);
    });

    test(
      "a model that is not downloaded is refused before anything is spawned",
      () async {
        final pool = failing(const UnavailableLocalModelStore());

        await expectLater(
          pool.serve(model.id, testLocalOptions()),
          throwsA(isA<LocalLlmFailure>()),
        );

        expect(pool.running.value, isEmpty);
        // Nothing on disk is nothing to offer, keeping the entry out of every
        // picker.
        expect(
          onDevice(
            const UnavailableLocalModelStore(),
          ).offered(ModelCatalog.empty, ModelHost.resolving()),
          isEmpty,
        );
      },
    );

    test("a model this build has never heard of is refused too", () async {
      final pool = failing();

      await expectLater(
        pool.serve("gone-in-a-later-build", testLocalOptions()),
        throwsA(isA<LocalLlmFailure>()),
      );

      expect(pool.running.value, isEmpty);
    });
  });
}

/// Says every catalog model is on disk, at a path nothing will open.
class _AlwaysInstalled extends LocalModelStore {
  const _AlwaysInstalled();

  @override
  Future<Set<String>> installed() async => const {};

  @override
  List<DownloadedModel> downloadedSync() => [
    for (final model in ggufCatalog)
      downloadedAs(model, file: "/nonexistent/${model.id}.gguf"),
  ];

  @override
  Stream<DownloadProgress> install(LocalModel model) => const Stream.empty();

  @override
  Future<void> delete(String id) async {}
}

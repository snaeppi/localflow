<script lang="ts">
    import Trash from "@lucide/svelte/icons/trash";
    import Card from "../Card.svelte";
    import DeviceButton from "../DeviceButton.svelte";
    import Divider from "../Divider.svelte";
    import InfoButton from "../InfoButton.svelte";
    import Page from "../Page.svelte";
    import Popup from "../Popup.svelte";
    import Row from "../Row.svelte";
    import SectionTitle from "../SectionTitle.svelte";
    import { settings, speechModelNames, type SpeechLanguage, type SpeechModel } from "../../settings.svelte";

    const european =
        "Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Greek, Hungarian, Italian, Latvian, Lithuanian, Maltese, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Spanish, Swedish, and Ukrainian";
    const global =
        "Arabic, Chinese, Dutch, English, French, German, Greek, Italian, Japanese, Korean, Polish, Portuguese, Spanish, and Vietnamese";
    const languages: { value: SpeechLanguage; title: string; separatorAfter?: boolean }[] = [
        { value: "automatic", title: "Automatic", separatorAfter: true },
        { value: "arabic", title: "Arabic" },
        { value: "chinese", title: "Chinese" },
        { value: "dutch", title: "Dutch" },
        { value: "english", title: "English" },
        { value: "french", title: "French" },
        { value: "german", title: "German" },
        { value: "greek", title: "Greek" },
        { value: "italian", title: "Italian" },
        { value: "japanese", title: "Japanese" },
        { value: "korean", title: "Korean" },
        { value: "polish", title: "Polish" },
        { value: "portuguese", title: "Portuguese" },
        { value: "spanish", title: "Spanish" },
        { value: "vietnamese", title: "Vietnamese" },
    ];
    const kinds: { kind: SpeechModel; badge: string; subtitle: string; info?: string; size: string }[] = [
        {
            kind: "english",
            badge: "EN",
            subtitle: "Parakeet Unified 0.6B · Most accurate for English · Works with cleanup",
            size: "614.1 MB",
        },
        {
            kind: "european",
            badge: "25 languages",
            subtitle: "Parakeet v3 0.6B · 25 European languages · Cleanup isn't available",
            info: `${european}. It recognizes the language as you speak and can't be set to one.`,
            size: "483.3 MB",
        },
        {
            kind: "global",
            badge: "14 languages",
            subtitle: "Cohere Transcribe 2 Nano · Chinese, Japanese, Korean, Arabic and more · Cleanup isn't available",
            info: `${global}. It recognizes the language as you speak, or you can name yours under Language once it's in use. For English the English model is more accurate, for the European languages the European model is as accurate, and both are about five times faster.`,
            size: "529.8 MB",
        },
    ];
    const installedCount = $derived(Object.values(settings.models).filter((m) => m.kind === "installed").length);
    let timers: Partial<Record<SpeechModel, ReturnType<typeof setInterval>>> = {};

    /** Simulated: a few seconds for what takes a minute or so on a fast connection. */
    function download(kind: SpeechModel) {
        settings.models[kind] = { kind: "downloading", fraction: 0 };
        timers[kind] = setInterval(() => {
            const state = settings.models[kind];
            if (state.kind !== "downloading") return clearInterval(timers[kind]);
            const fraction = Math.min(1, state.fraction + 0.02 + Math.random() * 0.03);
            settings.models[kind] = fraction >= 1 ? { kind: "installed" } : { kind: "downloading", fraction };
            if (fraction < 1) return;
            clearInterval(timers[kind]);
            settings.speechModel = kind; // As in the app, a model just downloaded is the one in use.
        }, 80);
    }

    function cancel(kind: SpeechModel) {
        clearInterval(timers[kind]);
        settings.models[kind] = { kind: "absent" };
    }

    function remove(kind: SpeechModel) {
        settings.models[kind] = { kind: "absent" };
        const installed = kinds.find((k) => settings.models[k.kind].kind === "installed");
        if (settings.speechModel === kind && installed) settings.speechModel = installed.kind;
    }
</script>

<Page
    title="Models"
    info="Speech is transcribed on this Mac. Each model is downloaded once from Hugging Face; remove the ones you don't use to free space."
>
    {#snippet trailing()}<DeviceButton />{/snippet}
    <SectionTitle title="Speech models" first />
    <Card>
        {#each kinds as model, i (model.kind)}
            {@const state = settings.models[model.kind]}
            {#if i > 0}<Divider />{/if}
            <div class="model">
                <div class="text">
                    <div class="name">
                        <span>{speechModelNames[model.kind]}</span>
                        <span class="badge">{model.badge}</span>
                        {#if model.info}<InfoButton text={model.info} />{/if}
                    </div>
                    <div class="subtitle">{model.subtitle}</div>
                </div>
                <div class="control">
                    {#if state.kind === "installed"}
                        {#if settings.speechModel === model.kind}
                            <span class="in-use">In use</span>
                        {:else}
                            <button class="push" onclick={() => (settings.speechModel = model.kind)}>Use</button>
                        {/if}
                        <button
                            class="trash"
                            disabled={installedCount === 1}
                            title={installedCount === 1 ? "Localflow needs one speech model" : `Remove (${model.size})`}
                            aria-label="Remove the {speechModelNames[model.kind]} model"
                            onclick={() => remove(model.kind)}
                        >
                            <Trash size={12} strokeWidth={1.8} />
                        </button>
                    {:else if state.kind === "downloading"}
                        <progress value={state.fraction}></progress>
                        <span class="percent">{Math.round(state.fraction * 100)}%</span>
                        <button class="push" onclick={() => cancel(model.kind)}>Cancel</button>
                    {:else}
                        <span class="in-use">{model.size}</span>
                        <button class="push" onclick={() => download(model.kind)}>Download</button>
                    {/if}
                </div>
            </div>
        {/each}
    </Card>
    {#if settings.speechModel === "global"}
        <SectionTitle title="Language" />
        <Card>
            <Row
                title="Language you speak"
                info="The Global model transcribes in this language. Automatic recognizes the language of each dictation, but it can pick the wrong one when a dictation is only a few seconds long."
            >
                <Popup
                    label="Language you speak"
                    value={settings.speechLanguage}
                    options={languages}
                    onchange={(v) => (settings.speechLanguage = v)}
                />
            </Row>
        </Card>
    {/if}
</Page>

<style>
    .model {
        display: flex;
        align-items: center;
        gap: 12px;
        min-height: 52px;
        padding: 10px 16px;
    }

    .text {
        flex: 1;
        display: flex;
        flex-direction: column;
        gap: 2px;
    }

    .name {
        display: flex;
        align-items: center;
        gap: 6px;
    }

    .badge {
        font-size: 9.5px;
        font-weight: 600;
        color: var(--label-2);
        padding: 2px 5px;
        border-radius: 4px;
        background: var(--fill-2);
    }

    .subtitle {
        font-size: 11px;
        color: var(--label-2);
    }

    .control {
        display: flex;
        align-items: center;
        gap: 10px;
    }

    .in-use,
    .percent {
        font-size: 12px;
        color: var(--label-2);
        font-variant-numeric: tabular-nums;
    }

    .trash {
        display: inline-flex;
        color: var(--label);
    }

    .trash:disabled {
        color: var(--label-3);
    }

    progress {
        width: 90px;
        height: 5px;
        -webkit-appearance: none;
        appearance: none;
        border: 0;
        border-radius: 3px;
        background: var(--fill-3);
        overflow: hidden;
    }

    progress::-webkit-progress-bar {
        background: var(--fill-3);
    }

    progress::-webkit-progress-value {
        background: var(--accent);
        border-radius: 3px;
    }

    progress::-moz-progress-bar {
        background: var(--accent);
    }
</style>

.pragma library

var namePattern = /^[a-z0-9][a-z0-9-]{0,59}$/

function isPackName(value) {
    return typeof value === "string" && namePattern.test(value)
}

function isVolume(value) {
    return typeof value === "number" && Math.floor(value) === value && value >= 0 && value <= 100
}

function previewCommand(name) {
    return isPackName(name) ? "yap preview " + name : ""
}

function selectCommand(name) {
    return isPackName(name) ? "yap " + name : ""
}

function volumeCommand(level) {
    return isVolume(level) ? "yap volume " + level : ""
}

function firstLine(text, fallback) {
    var lines = String(text === undefined || text === null ? "" : text).split("\n")
    for (var i = 0; i < lines.length; ++i) {
        var line = lines[i].trim()
        if (line.length > 0)
            return line.slice(0, 120)
    }
    return fallback
}

function parsePacks(text) {
    var parsed
    try {
        parsed = JSON.parse(text)
    } catch (error) {
        return null
    }
    if (!Array.isArray(parsed))
        return null
    var packs = []
    for (var i = 0; i < parsed.length; ++i) {
        var entry = parsed[i]
        if (!entry || !isPackName(entry.name) || !(Number(entry.clips) > 0))
            continue
        packs.push({
            name: entry.name,
            title: typeof entry.title === "string" && entry.title.length > 0 ? entry.title : entry.name,
            author: typeof entry.author === "string" ? entry.author : "",
            clips: Number(entry.clips) || 0,
            current: entry.current === true,
            favorite: entry.favorite === true,
            local: entry.local === true
        })
    }
    return packs
}

function parseStatus(text) {
    var parsed
    try {
        parsed = JSON.parse(text)
    } catch (error) {
        return null
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed))
        return null
    var volume = Number(parsed.volume)
    return {
        mode: typeof parsed.mode === "string" ? parsed.mode : "",
        active: parsed.active === true,
        quiet: parsed.quiet === true,
        volume: isVolume(volume) ? volume : 100
    }
}

function indexOf(packs, name) {
    for (var i = 0; i < packs.length; ++i) {
        if (packs[i].name === name)
            return i
    }
    return -1
}

function step(packs, current, delta) {
    if (!Array.isArray(packs) || packs.length === 0)
        return ""
    var size = packs.length
    var index = indexOf(packs, current)
    if (index < 0)
        index = delta > 0 ? -1 : 0
    var next = ((index + delta) % size + size) % size
    return packs[next].name
}

#!/usr/bin/ruby
# Keeps the app's texts in step in every language. Translations/README.md explains the whole system.
#
#   scripts/translations.rb check [FOLDER ...]      check every language
#   scripts/translations.rb format                  sort and tidy every text file
#   scripts/translations.rb export LANGUAGE         print a package to translate (JSON)
#   scripts/translations.rb import LANGUAGE FILE    write a translated package into the app
#   scripts/translations.rb review LANGUAGE         list texts that may not use the word list
require "json"

# Stop quietly when the reader has seen enough, as in “review de | head”.
Signal.trap("PIPE", "SYSTEM_DEFAULT")

ROOT = File.expand_path("..", __dir__)
RESOURCES = File.join(ROOT, "Resources")
GLOSSARY = File.join(ROOT, "Translations", "glossary.json")
RULES = File.join(ROOT, "Translations", "style.md")
SOURCE = "en"
TABLES = ["Localizable", "InfoPlist"].freeze

KEY = /\A[a-z0-9]+(?:[._][a-z0-9]+)*\z/
PLACEHOLDER = /%\{[a-z_]+\}|%(?:[0-9]+\$)?[a-zA-Z@]/
# Names from inside the program that mean nothing to the people who use it.
TECHNICAL = /RC003|ATVV|\bHID\b|\bUUID\b|virtual[ -]transport/i
# Wordy patterns that sound like a machine wrote them: “not X, and not Y either”, “not X but Y”, “never”.
# Translations/style.md says what to write instead.
WORDY = {
  "en" => /\b(?:neither|nor|not only|not just|never)\b/i,
  "zh-Hans" => /[不没无][^。；：]*，也[不没无]|不是[^。]*而是|而不是|从不|绝不|不受影响/,
  "zh-Hant" => /[不沒無][^。；：]*，也[不沒無]|不是[^。]*而是|而不是|從不|絕不|不受影響/
}.freeze
# The choice “Never” in a menu is one word, and the right one.
MAY_SAY_NEVER = ["settings.general.action_feedback.off"].freeze
# Some languages have no word for this one, so the app leaves it out.
MAY_BE_EMPTY = ["statistics.metric.count_unit"].freeze

Text = Struct.new(:value, :comment)

def read(path)
  texts = {}
  comment = nil
  File.foreach(path, encoding: "UTF-8") do |line|
    if (match = line.match(%r{\A/\* (.*) \*/$}))
      comment = match[1]
    elsif (match = line.match(/\A"([^"]+)" = "(.*)";$/))
      abort "#{path}: #{match[1]} appears twice" if texts.key?(match[1])
      texts[match[1]] = Text.new(match[2], comment)
      comment = nil
    elsif !line.strip.empty?
      abort "#{path}: cannot read this line: #{line}"
    end
  end
  texts
end

def write(path, texts)
  group = nil
  lines = texts.sort.flat_map do |key, text|
    start = group && group != key[/\A[^.]+/] ? [""] : []
    group = key[/\A[^.]+/]
    start + ["/* #{text.comment} */", "\"#{key}\" = \"#{text.value}\";"]
  end
  File.write(path, lines.join("\n") + "\n")
end

def file(folder, table)
  File.join(folder, "#{table}.strings")
end

def folder(language)
  File.join(RESOURCES, "#{language}.lproj")
end

def language_of(folder)
  File.basename(folder, ".lproj")
end

def languages
  Dir[File.join(RESOURCES, "*.lproj")].map { |path| language_of(path) }.sort
end

def glossary
  File.exist?(GLOSSARY) ? JSON.parse(File.read(GLOSSARY, encoding: "UTF-8")) : []
end

# Chinese, Japanese and Korean letters are about twice as wide as Latin ones.
def width(text)
  text.gsub(/\\(.)/, '\1').each_char.sum { |c| c.match?(/[\u1100-\u11ff\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\uff00-\uff60]/) ? 2 : 1 }
end

def limit(comment)
  comment.to_s[/\[max (\d+)\]/, 1]&.to_i
end

# The buttons and pages that a text names, so that it always gives their real name.
def quoted(comment)
  comment.to_s[/\[quotes ([^\]]+)\]/, 1].to_s.split(", ")
end

# Making a pattern takes much longer than using it, so every word gets only one.
PATTERNS = Hash.new do |patterns, word|
  # Languages written without spaces have no word borders to look for.
  border = word.match?(/[\u2e80-\ua4cf\uac00-\ud7a3]/) ? ["", ""] : ["(?<![[:alnum:]-])", "(?![[:alnum:]-])"]
  # A word with a capital letter is only found like that: “APP” is wrong, “App” is not.
  patterns[word] = Regexp.new(border.join(Regexp.escape(word)), word == word.downcase ? Regexp::IGNORECASE : 0)
end

def uses?(text, word)
  text.match?(PATTERNS[word])
end

def problems(source, translated, language, terms)
  found = []
  (source.keys - translated.keys).each { |key| found << "#{key}: missing" }
  (translated.keys - source.keys).each { |key| found << "#{key}: is not in the English file" }
  avoid = terms.flat_map { |term| (term.dig("avoid", language) || []).map { |word| [word, term["terms"][language]] } }
  translated.each do |key, text|
    original = source[key] or next
    if text.value.empty?
      found << "#{key}: is empty" unless MAY_BE_EMPTY.include?(key)
      next
    end
    found << "#{key}: the placeholders differ from the English text" if text.value.scan(PLACEHOLDER).sort != original.value.scan(PLACEHOLDER).sort
    found << "#{key}: the link needs [ ] as in the English text" if text.value.scan(/[\[\]]/).join != original.value.scan(/[\[\]]/).join
    found << "#{key}: uses a technical name" if text.value.match?(TECHNICAL)
    if (words = text.value[WORDY.fetch(language, /(?!)/)]) && !MAY_SAY_NEVER.include?(key)
      found << "#{key}: “#{words}” is wordy; say it directly (see style.md)"
    end
    found << "#{key}: has a space at the start or end" if text.value != text.value.strip && original.value == original.value.strip
    found << "#{key}: still shows its key" if text.value == key
    if (max = limit(original.comment)) && width(text.value) > max
      found << "#{key}: is #{width(text.value)} letters wide, but there is room for #{max}"
    end
    quoted(original.comment).each do |name|
      label = translated[name] ? translated[name].value.sub(/[…⋯]\z/, "") : name
      found << "#{key}: should name “#{label}” (#{name})" unless text.value.include?(label)
    end
    avoid.each { |word, better| found << "#{key}: says “#{word}”; the word list says “#{better}”" if uses?(text.value, word) }
  end
  found
end

def outdated(source, translated)
  translated.select { |key, text| source[key] && text.comment != source[key].value }.keys
end

def check(folders)
  source_folder = folders.find { |path| language_of(path) == SOURCE } or abort "The English texts are missing."
  terms = glossary
  failed = false
  sources = TABLES.to_h { |table| [table, read(file(source_folder, table))] }
  abort "The English texts are empty." if sources["Localizable"].empty?
  sources["Localizable"].each do |key, text|
    abort "#{key}: is not a valid key" unless key.match?(KEY)
    abort "#{key}: needs a comment that says where the text is used" if text.comment.to_s.empty?
  end
  folders.each do |path|
    language = language_of(path)
    found = TABLES.flat_map do |table|
      translated = read(file(path, table))
      old = language == SOURCE ? [] : outdated(sources[table], translated)
      puts "#{language}: #{old.size} texts were translated from an older English text (see export)" unless old.empty?
      problems(sources[table], translated, language, terms)
    end
    terms.each { |term| found << "the word list has no “#{term["id"]}”" if term["terms"][language].to_s.empty? }
    found.each { |problem| warn "#{language}: #{problem}" }
    failed ||= !found.empty?
  end
  exit 1 if failed
end

# Everything a translator needs, in one file: the rules, the word list and the texts with their comments.
# For a language that exists already, only the new and changed texts are included.
def export(language)
  source = read(file(folder(SOURCE), "Localizable"))
  info = read(file(folder(SOURCE), "InfoPlist"))
  current = TABLES.map { |table| File.exist?(file(folder(language), table)) ? read(file(folder(language), table)) : {} }.reduce(:merge)
  terms = glossary
  texts = source.merge(info).reject { |key, text| current[key] && current[key].comment == text.value }
  puts JSON.pretty_generate(
    "language" => language,
    "how" => "Fill in every empty “translation”, first in “words”, then in “texts”. Follow “rules”. Change nothing else.",
    "rules" => File.read(RULES, encoding: "UTF-8"),
    "words" => terms.map { |term| term.slice("id", "meaning", "note").merge("en" => term["terms"][SOURCE], "translation" => term["terms"][language].to_s) },
    "texts" => texts.map do |key, text|
      used = terms.select { |term| uses?(text.value, term["terms"][SOURCE]) }.map { |term| term["id"] }
      { "key" => key, "use" => text.comment, "en" => text.value, "words" => used, "translation" => current[key]&.value.to_s }
    end
  )
end

def import(language, path)
  package = JSON.parse(File.read(path, encoding: "UTF-8"))
  terms = glossary
  (package["words"] || []).each do |word|
    term = terms.find { |known| known["id"] == word["id"] } or next
    term["terms"][language] = word["translation"] unless word["translation"].to_s.empty?
  end
  File.write(GLOSSARY, JSON.pretty_generate(terms) + "\n")
  translations = (package["texts"] || []).to_h { |text| [text["key"], text["translation"]] }
  Dir.mkdir(folder(language)) unless Dir.exist?(folder(language))
  TABLES.each do |table|
    path = file(folder(language), table)
    texts = File.exist?(path) ? read(path) : {}
    read(file(folder(SOURCE), table)).each do |key, text|
      value = translations[key] or next
      # The English text is kept as the comment, so a later change to it shows up in “check”.
      texts[key] = Text.new(value.gsub("\n", "\\n").gsub(/(?<!\\)"/, "\\\""), text.value)
    end
    write(path, texts)
  end
end

def review(language)
  source = read(file(folder(SOURCE), "Localizable"))
  translated = read(file(folder(language), "Localizable"))
  glossary.each do |term|
    word = term["terms"][language].to_s
    next if word.empty?
    source.each do |key, text|
      next unless translated[key] && uses?(text.value, term["terms"][SOURCE])
      puts "#{term["id"]} (#{word})\t#{key}\t#{text.value}\t#{translated[key].value}" unless translated[key].value.downcase.include?(word.downcase)
    end
  end
end

def format_all
  languages.each do |language|
    TABLES.each { |table| write(file(folder(language), table), read(file(folder(language), table))) }
  end
end

command, *arguments = ARGV
case command
when "check" then check(arguments.empty? ? languages.map { |language| folder(language) } : arguments)
when "format" then format_all
when "export" then arguments.size == 1 ? export(arguments[0]) : abort("usage: translations.rb export LANGUAGE")
when "import" then arguments.size == 2 ? import(*arguments) : abort("usage: translations.rb import LANGUAGE FILE")
when "review" then arguments.size == 1 ? review(arguments[0]) : abort("usage: translations.rb review LANGUAGE")
else abort File.readlines(__FILE__).drop(2).take(6).map { |line| line.delete_prefix("# ").delete_prefix("#") }.join
end

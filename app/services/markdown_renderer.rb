# Minimal markdown-to-HTML renderer for the public privacy policy page.
# Supports exactly what docs/PRIVACY.md uses: headings, tables, bullet lists,
# bold and links. Content is HTML-escaped before conversion so the document
# can never inject markup into the page.
class MarkdownRenderer
  SAFE_LINK_SCHEME = %r{\A(?:https?://|mailto:|#|/(?!/))}i
  HTML_ESCAPES = {
    "&" => "&amp;",
    "<" => "&lt;",
    ">" => "&gt;",
    '"' => "&quot;",
    "'" => "&#39;"
  }.freeze

  def initialize(markdown)
    @text = markdown.to_s.gsub(/[&<>"']/, HTML_ESCAPES)
  end

  def to_html
    html = headings
    html = inline(html)
    wrap_blocks(html)
  end

  private

  def headings
    out = @text.dup
    out = out.gsub(/^### (.+)$/) { "<h3>#{Regexp.last_match(1)}</h3>" }
    out = out.gsub(/^## (.+)$/) { "<h2>#{Regexp.last_match(1)}</h2>" }
    out.gsub(/^# (.+)$/) { "<h1>#{Regexp.last_match(1)}</h1>" }
  end

  def inline(text)
    text = text.gsub(/\*\*(.+?)\*\*/) { "<strong>#{Regexp.last_match(1)}</strong>" }
    linkify(text)
  end

  def linkify(text)
    text.gsub(/\[(.+?)\]\((.+?)\)/) do
      label = Regexp.last_match(1)
      href = Regexp.last_match(2).strip
      if href.match?(SAFE_LINK_SCHEME)
        %(<a href="#{href}" target="_blank" rel="noopener noreferrer">#{label}</a>)
      else
        label
      end
    end
  end

  def wrap_blocks(html)
    out = []
    table_buffer = []

    html.lines.each do |line|
      if table_row?(line)
        table_buffer << line.strip
        next
      end

      out << render_table(table_buffer) unless table_buffer.empty?
      table_buffer = []

      out << wrap_paragraph(line.strip)
    end
    out << render_table(table_buffer) unless table_buffer.empty?

    # Wrap consecutive <li> elements in <ul> and collapse blank lines.
    out.join("\n").gsub(%r{(?:<li>.*?</li>\n?)+}) { "<ul>\n#{Regexp.last_match(0)}</ul>" }
  end

  def table_row?(line)
    line.strip.start_with?("|") && line.include?("|")
  end

  def wrap_paragraph(stripped)
    if stripped.start_with?("- ")
      "<li>#{stripped.delete_prefix('- ')}</li>"
    elsif stripped.empty?
      ""
    elsif stripped.match?(/\A<(?:h[123]|table|ul|ol|li)\b/)
      stripped # already block-level HTML (heading, table, wrapped list)
    else
      "<p>#{stripped}</p>"
    end
  end

  def render_table(rows)
    body = rows.grep_v(/\|[- :]+\|/)
    return "" if body.empty?

    cells = ->(row) { row.split("|").map(&:strip).reject(&:empty?) }
    thead = "<thead><tr>#{cells.call(body.first).map { |c| "<th>#{c}</th>" }.join}</tr></thead>"
    tbody = "<tbody>#{body.drop(1).map { |r| "<tr>#{cells.call(r).map { |c| "<td>#{c}</td>" }.join}</tr>" }.join}</tbody>"
    "<table>#{thead}#{tbody}</table>"
  end
end

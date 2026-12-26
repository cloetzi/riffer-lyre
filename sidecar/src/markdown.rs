use pulldown_cmark::{Event, Options, Parser, html};

pub fn to_html(markdown: &str) -> String {
    let options = Options::ENABLE_TABLES | Options::ENABLE_STRIKETHROUGH;
    let events = Parser::new_ext(markdown, options).map(|event| match event {
        Event::Html(text) | Event::InlineHtml(text) => Event::Text(text),
        Event::SoftBreak => Event::HardBreak,
        event => event,
    });
    let mut rendered = String::new();
    html::push_html(&mut rendered, events);
    rendered
}

#[cfg(test)]
mod tests {
    use super::to_html;

    #[test]
    fn shows_html_as_text() {
        assert_eq!(to_html("a List<String> b"), "<p>a List&lt;String&gt; b</p>\n");
        assert_eq!(to_html("<div>x</div>"), "&lt;div&gt;x&lt;/div&gt;");
    }

    #[test]
    fn keeps_the_line_breaks_of_a_chat_message() {
        assert_eq!(to_html("**one**\ntwo"), "<p><strong>one</strong><br />\ntwo</p>\n");
    }
}

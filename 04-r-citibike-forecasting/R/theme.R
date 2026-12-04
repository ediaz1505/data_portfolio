# Shared chart style, matching the charts in the other portfolio projects.
TXT <- "#191919"; TXT2 <- "#666666"; GRID <- "#e6e6e6"
BLUE <- "#257de0"; ORANGE <- "#f47230"; GRAY <- "#b8b8b8"; LIGHTBLUE <- "#a9cdf5"

theme_portfolio <- function() {
  ggplot2::theme_minimal(base_size = 11) +
    ggplot2::theme(
      text = ggplot2::element_text(color = TXT),
      plot.title = ggplot2::element_text(face = "bold", size = 15, margin = ggplot2::margin(b = 4)),
      plot.subtitle = ggplot2::element_text(color = TXT2, size = 10, margin = ggplot2::margin(b = 12)),
      plot.caption = ggplot2::element_text(color = TXT2, size = 7.5, hjust = 0, margin = ggplot2::margin(t = 12)),
      plot.title.position = "plot", plot.caption.position = "plot",
      axis.title = ggplot2::element_text(color = TXT2, size = 10),
      axis.text = ggplot2::element_text(color = TXT2),
      panel.grid.minor = ggplot2::element_blank(),
      panel.grid.major = ggplot2::element_line(color = GRID, linewidth = 0.4),
      legend.position = "top", legend.justification = "left", legend.title = ggplot2::element_blank(),
      plot.background = ggplot2::element_rect(fill = "white", color = NA),
      plot.margin = ggplot2::margin(14, 18, 10, 14)
    )
}

save_chart <- function(plot, file, width = 9, height = 5.5) {
  ggplot2::ggsave(file.path("images", file), plot, width = width, height = height, dpi = 150, bg = "white")
  message("saved images/", file)
}

millions <- scales::label_number(scale = 1e-6, suffix = "M", accuracy = 0.1)
thousands <- scales::label_number(scale = 1e-3, suffix = "K", accuracy = 1)

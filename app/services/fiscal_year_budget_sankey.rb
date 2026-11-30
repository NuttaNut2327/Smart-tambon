# Layout for the finance overview Sankey: where the money comes from (column 0), the year's total (column 1)
# and where it goes (column 2). Coordinates are in viewBox units; the partial only draws what this computes.
class FiscalYearBudgetSankey
  Node = Struct.new(:key, :label, :amount, :column, :x, :y, :height)
  # thickness = amount × scale; source_y/target_y are the ribbon's top edge at each end.
  Link = Struct.new(:from, :to, :amount, :path, :thickness, :source_y, :target_y)

  NODE_WIDTH = 14
  GAP = 8
  MIN_NODE_HEIGHT = 2
  LABEL_LINE = 14
  # Room inside the viewBox for labels: column 0 labels sit left of the nodes, column 2 labels right of them,
  # the total label above the total node, and the last label (usually "คงเหลือ") must not be cut off.
  PAD_LEFT = 170
  PAD_RIGHT = 170
  PAD_TOP = 30
  PAD_BOTTOM = 18

  OWN_LABEL = "รายได้จัดเก็บเอง"
  TOTAL_LABEL = "รวม"
  BALANCE_LABEL = "คงเหลือ"

  attr_reader :width, :height, :mode, :revenue_total, :expense_total, :scale

  def initialize(summary, mode: :planned, width: 760, height: 380)
    @summary = summary
    @mode = mode.to_sym == :actual ? :actual : :planned
    @width = width
    @height = height
    build
  end

  def nodes = @nodes
  def links = @links
  def empty? = total.zero?
  def total = [revenue_total, expense_total].max

  def balance = [revenue_total - expense_total, 0].max
  def deficit = [expense_total - revenue_total, 0].max

  def node(key) = @nodes.find { |node| node.key == key }

  def plot_top = PAD_TOP
  def plot_bottom = height - PAD_BOTTOM

  # Label centres for one column: level with each node, pushed at least LABEL_LINE apart and kept inside
  # plot_top..plot_bottom so neither the top label nor the last one (usually "คงเหลือ") is clipped.
  def label_positions(column)
    column_nodes = @nodes.select { |node| node.column == column }
    positions = column_nodes.map { |node| node.y + node.height / 2.0 }
    positions.each_index do |i|
      floor = i.zero? ? plot_top : positions[i - 1] + LABEL_LINE
      positions[i] = [positions[i], floor].max
    end
    (positions.size - 1).downto(0) do |i|
      cap = i == positions.size - 1 ? plot_bottom : positions[i + 1] - LABEL_LINE
      positions[i] = [positions[i], cap].min
    end
    column_nodes.map(&:key).zip(positions).to_h
  end

  private

  def build
    sources = source_amounts
    targets = target_amounts
    @revenue_total = sources.sum(BigDecimal("0")) { |_, _, amount| amount }
    @expense_total = targets.sum(BigDecimal("0")) { |_, _, amount| amount }
    targets << ["balance", BALANCE_LABEL, balance] if balance.positive?
    sources.reject! { |_, _, amount| amount.zero? }
    targets.reject! { |_, _, amount| amount.zero? }
    @nodes = []
    @links = []
    return if empty?

    plot_height = plot_bottom - plot_top
    @scale = fit_scale([sources, targets], plot_height)

    total_node = Node.new("total", TOTAL_LABEL, total, 1, (width - NODE_WIDTH) / 2.0, nil, (total * @scale).to_f)
    total_node.y = plot_top + (plot_height - total_node.height) / 2.0
    # In a deficit the revenue nodes start level with total's top, unless their gaps would push them past the bottom.
    left_top = ([total_node.y, plot_bottom - span(sources, @scale)].min if deficit.positive?)
    left = place_column(sources, 0, PAD_LEFT, left_top, plot_height)
    right = place_column(targets, 2, width - PAD_RIGHT - NODE_WIDTH, nil, plot_height)
    @nodes = left + [total_node] + right

    offset = 0.0
    left.each do |source|
      @links << link(source, total_node, source.y, total_node.y + offset)
      offset += (source.amount * @scale).to_f
    end
    offset = 0.0
    right.each do |target|
      @links << link(total_node, target, total_node.y + offset, target.y)
      offset += (target.amount * @scale).to_f
    end
  end

  def source_amounts
    rows = @summary.rows(:revenue).index_by(&:category)
    own = FiscalYearBudget::OWN_REVENUE.sum(BigDecimal("0")) { |category| amount(rows[category]) }
    [["own", OWN_LABEL, own]] + %w[shared_tax general_grant].map { |category| [category, rows[category].label, amount(rows[category])] }
  end

  def target_amounts
    @summary.rows(:expense).map { |row| [row.category, row.label, amount(row)] }
  end

  # Planned mode shows the after-amendment budget; a category amended below zero draws nothing.
  def amount(row)
    value = mode == :actual ? row.actual : row.revised
    [value.to_d, BigDecimal("0")].max
  end

  def node_height(amount, scale) = [(amount * scale).to_f, MIN_NODE_HEIGHT].max
  def span(entries, scale) = entries.sum { |_, _, amount| node_height(amount, scale) } + GAP * [entries.size - 1, 0].max

  # Largest scale at which every column, gaps and 2px minimum heights included, fits the plot height.
  def fit_scale(columns, plot_height)
    high = plot_height / total.to_f
    return high if columns.all? { |entries| span(entries, high) <= plot_height }

    low = 0.0
    40.times do
      mid = (low + high) / 2
      columns.all? { |entries| span(entries, mid) <= plot_height } ? low = mid : high = mid
    end
    low
  end

  # Stacks a column with GAP between nodes, centred vertically unless a top edge is given.
  def place_column(entries, column, x, top, plot_height)
    heights = entries.map { |_, _, amount| node_height(amount, @scale) }
    y = top || plot_top + (plot_height - span(entries, @scale)) / 2.0
    entries.zip(heights).map do |(key, label, amount), size|
      Node.new(key, label, amount, column, x, y, size).tap { y += size + GAP }
    end
  end

  def link(source, target, source_y, target_y)
    amount = [source.amount, target.amount].min
    thickness = (amount * @scale).to_f
    x0 = source.x + NODE_WIDTH
    x1 = target.x
    mid = (x0 + x1) / 2.0
    points = [x0, source_y, mid, source_y, mid, target_y, x1, target_y, x1, target_y + thickness,
              mid, target_y + thickness, mid, source_y + thickness, x0, source_y + thickness].map { |value| format_number(value) }
    path = format("M%s,%s C%s,%s %s,%s %s,%s L%s,%s C%s,%s %s,%s %s,%s Z", *points)
    Link.new(source.key, target.key, amount, path, thickness, source_y, target_y)
  end

  def format_number(value) = value.to_f.round(2).to_s
end

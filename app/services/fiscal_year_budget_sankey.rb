# Layout for the finance overview Sankey: where the money comes from (column 0), the year's total (column 1)
# and where it goes (column 2). Coordinates are in viewBox units; the partial only draws what this computes.
class FiscalYearBudgetSankey
  Node = Struct.new(:key, :label, :amount, :column, :x, :y, :height)
  Link = Struct.new(:from, :to, :amount, :path)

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

  attr_reader :width, :height, :mode, :revenue_total, :expense_total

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

  # Label baselines for one column, centred on each node and pushed apart so neighbouring labels never overlap.
  def label_positions(column)
    column_nodes = @nodes.select { |node| node.column == column }
    positions = column_nodes.map { |node| node.y + node.height / 2.0 }
    (1...positions.size).each { |i| positions[i] = [positions[i], positions[i - 1] + LABEL_LINE].max }
    limit = height - PAD_BOTTOM / 2.0
    (positions.size - 1).downto(0) do |i|
      cap = i == positions.size - 1 ? limit : positions[i + 1] - LABEL_LINE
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

    plot_height = height - PAD_TOP - PAD_BOTTOM
    busiest = [sources.size, targets.size, 1].max
    @scale = (plot_height - GAP * (busiest - 1)) / total.to_f

    total_node = Node.new("total", TOTAL_LABEL, total, 1, (width - NODE_WIDTH) / 2.0, nil, total * @scale)
    total_node.y = PAD_TOP + (plot_height - total_node.height) / 2.0
    left = place_column(sources, 0, PAD_LEFT, deficit.positive? ? total_node.y : nil, plot_height)
    right = place_column(targets, 2, width - PAD_RIGHT - NODE_WIDTH, nil, plot_height)
    @nodes = left + [total_node] + right

    offset = 0.0
    left.each do |source|
      @links << link(source, total_node, source.y, total_node.y + offset)
      offset += source.amount * @scale
    end
    offset = 0.0
    right.each do |target|
      @links << link(total_node, target, total_node.y + offset, target.y)
      offset += target.amount * @scale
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

  # Stacks a column with GAP between nodes, centred vertically unless a top edge is given.
  def place_column(entries, column, x, top, plot_height)
    heights = entries.map { |_, _, amount| [amount * @scale, MIN_NODE_HEIGHT].max }
    span = heights.sum + GAP * (entries.size - 1)
    y = top || PAD_TOP + (plot_height - span) / 2.0
    entries.zip(heights).map do |(key, label, amount), node_height|
      Node.new(key, label, amount, column, x, y, node_height).tap { y += node_height + GAP }
    end
  end

  def link(source, target, source_y, target_y)
    amount = [source.amount, target.amount].min
    thickness = amount * @scale
    x0 = source.x + NODE_WIDTH
    x1 = target.x
    mid = (x0 + x1) / 2.0
    points = [x0, source_y, mid, source_y, mid, target_y, x1, target_y, x1, target_y + thickness,
              mid, target_y + thickness, mid, source_y + thickness, x0, source_y + thickness].map { |value| format_number(value) }
    path = format("M%s,%s C%s,%s %s,%s %s,%s L%s,%s C%s,%s %s,%s %s,%s Z", *points)
    Link.new(source.key, target.key, amount, path)
  end

  def format_number(value) = value.to_f.round(2).to_s
end

struct ContainerTracker {
    struct Item {
        let block: Int
        let marker: Int
        let indentation: Int
    }

    private(set) var prefix = ContainerPrefix()
    private(set) var items: [Item?] = []

    init() {}

    init(at index: Int, in blocks: [RenderedBlock], depth: Int? = nil) {
        for (position, container) in blocks[index].block.containers.prefix(depth ?? .max).enumerated() {
            guard container.isItem else {
                add(.quote, nil)
                continue
            }
            add(readingMarkerFrom: blocks.markerIndex(ofContainer: position, for: index), in: blocks)
        }
    }

    mutating func advance(to index: Int, in blocks: [RenderedBlock]) {
        let block = blocks[index].block
        guard !block.range.isEmpty else { return }
        let kept = zip(block.containers, items).prefix { container, item in !container.holdsMarker && container.isItem == (item != nil) }.count
        prefix = prefix.first(kept)
        items = Array(items.prefix(kept))
        for container in block.containers[prefix.steps.count...] {
            if container.isItem {
                add(readingMarkerFrom: container.holdsMarker ? index : nil, in: blocks)
            } else {
                add(.quote, nil)
            }
        }
    }

    private mutating func add(readingMarkerFrom index: Int?, in blocks: [RenderedBlock]) {
        guard let index else { return add(.indentation(0), nil) }
        let marker = blocks[index].readMarker(after: prefix, depth: prefix.steps.count)
        add(.indentation(marker.width), Item(block: index, marker: marker.offset, indentation: marker.indentation))
    }

    private mutating func add(_ step: ContainerPrefix.Step, _ item: Item?) {
        prefix = prefix.adding(step)
        items.append(item)
    }
}

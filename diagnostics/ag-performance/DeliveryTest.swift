// Run with the compatibility ScrollPosition and SettledPosition on the Mac.
@main struct TestScrollDelivery {
    @MainActor static func main() {
        var history: [Int] = []
        var model = ScrollPosition(id: 1)
        let binding = Binding(get: { model }, set: {
            model = $0
            history.append(model.viewID(type: Int.self) ?? -1)
        })
        let delivery = SettledPosition()
        func wait(_ seconds: Double = 0.32) {
            RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        }
        for i in 2...25 { delivery.record(i, model, binding) }
        wait(0.06)
        delivery.record(26, model, binding)
        wait(0.10)
        precondition(history.isEmpty)
        wait()
        precondition(history == [26] && model.isPositionedByUser)
        delivery.record(27, model, binding)
        delivery.record(26, model, binding)
        wait()
        precondition(history == [26])
        delivery.record(28, model, binding)
        model.scrollTo(id: 45)
        wait()
        precondition(model.viewID(type: Int.self) == 45 && history == [26])
        delivery.record(29, model, binding)
        delivery.cancel()
        wait()
        precondition(history == [26])
        delivery.record(30, model, binding)
        wait()
        precondition(history == [26,30])
        print("Passed burst, reversal, programmatic request, cancellation and reuse checks")
    }
}

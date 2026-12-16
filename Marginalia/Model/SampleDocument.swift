import UIKit

/// Generates the tutorial PDF: a short how-to followed by a made-up case to
/// practise on. Everything here is fictional.
enum SampleDocument {
    static let pages: [(title: String?, body: String)] = [
        ("Welcome to Marginalia",
         """
         Marginalia is a reading workspace. Your document sits on the left and a blank workspace sits on the right.

         1. Select any text in this document. A bar appears at the bottom of the page.

         2. Tap a colour to highlight the text, or tap "Excerpt" to send it to the workspace as a card.

         3. Every excerpt card remembers exactly where it came from. Tap a card and the document jumps straight back to that passage.

         4. Drag cards around to build your argument. Switch the workspace to Connect, then tap two cards to draw a line between them.

         5. Switch to Ink to write or draw on the workspace with Apple Pencil or your finger.

         6. Double-tap an empty spot on the workspace to add your own note.

         7. Use the magnifying glass at the top to search every document in the project at once.

         The next pages contain a short, made-up case. Try pulling out the facts, the issue, the holding and the reasoning, and arrange them into a brief.
         """),
        ("Harlow v. Brightwater Ferry Co.",
         """
         Supreme Court of the State of Westmere. Fictional opinion prepared for practice only.

         FACTS. On the evening of March 3, the plaintiff, Evelyn Harlow, boarded the defendant's passenger ferry at Pier 9. The crossing was delayed by fog. While passengers waited, a crew member mopped the upper deck but placed no warning sign. The plaintiff slipped on the wet deck, fractured her wrist, and missed six weeks of work.

         The defendant argued that the fog, not its crew, caused the accident, and that a passenger on a ferry must expect wet surfaces. The trial court granted summary judgment for the defendant. The plaintiff appealed.

         ISSUE. Whether a common carrier that creates a hazard on its own vessel owes its passengers a duty of care to warn of that hazard, even where the weather also contributed to the danger.
         """),
        (nil,
         """
         HOLDING. We hold that a common carrier owes its passengers a duty of care to warn of a hazard it has itself created. The presence of a natural condition, such as fog or rain, does not relieve the carrier of that duty where its own conduct made the danger worse.

         REASONING. A duty of care arises where the defendant's conduct creates a foreseeable risk of harm to a person within its control. Passengers on a ferry are within the carrier's control in a way that ordinary visitors to a pier are not: they cannot leave until the vessel docks.

         The defendant relies on the open and obvious doctrine. But a freshly mopped deck at night, in fog, is not obvious to a passenger who did not see it being mopped. Foreseeability turns on what the carrier knew, not on what the passenger might have guessed.

         There is no duty where the danger arises solely from the weather and the carrier has done nothing to increase it. That is not this case.
         """),
        (nil,
         """
         DISPOSITION. The summary judgment is reversed and the matter is remanded for trial on the question of breach and damages.

         DISSENT (Okafor, J.). I would affirm. The majority's rule makes carriers insurers against every slip on a wet deck. Ferries are wet by nature. A reasonable passenger in fog expects the deck to be slick, and the open and obvious doctrine should apply with full force. The duty of care the majority announces has no sensible limit.

         Study questions:
         • How does the majority distinguish hazards created by the carrier from hazards created by the weather?
         • Is the dissent's "no sensible limit" objection persuasive?
         • Would the result change if a warning sign had been placed but had blown over in the wind?
         """)
    ]

    static func makePDF() -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let textRect = pageRect.insetBy(dx: 72, dy: 72)

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont(name: "Georgia-Bold", size: 22) ?? .boldSystemFont(ofSize: 22),
            .foregroundColor: UIColor.black
        ]
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.paragraphSpacing = 6
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont(name: "Georgia", size: 12.5) ?? .systemFont(ofSize: 12.5),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph
        ]

        return renderer.pdfData { context in
            for (index, page) in pages.enumerated() {
                context.beginPage()
                let text = NSMutableAttributedString()
                if let title = page.title {
                    text.append(NSAttributedString(string: title + "\n\n", attributes: titleAttrs))
                }
                text.append(NSAttributedString(string: page.body, attributes: bodyAttrs))
                text.draw(in: textRect)

                let footer = NSAttributedString(string: "\(index + 1)", attributes: [
                    .font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.gray
                ])
                footer.draw(at: CGPoint(x: pageRect.midX - 4, y: pageRect.maxY - 40))
            }
        }
    }
}

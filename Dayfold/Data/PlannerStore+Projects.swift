import Foundation

/// Projects: making and changing them, and putting tasks in their phases.
extension PlannerStore {
    func project(_ id: UUID?) -> Project? { projects.first { $0.id == id } }

    /// Those being worked on, in the order they were made.
    var openProjects: [Project] { projects.filter { $0.finishedAt == nil } }

    /// Those put away, the latest first.
    var finishedProjects: [Project] {
        projects.filter { $0.finishedAt != nil }.sorted { $0.finishedAt ?? .distantPast > $1.finishedAt ?? .distantPast }
    }

    func tasks(in project: Project) -> [PlannerTask] { tasks.filter { $0.place?.projectID == project.id } }

    func outline(of project: Project) -> [PhaseOutline] { project.outline(of: tasks) }

    /// The project a task is in, and the phase of it.
    func placement(of task: PlannerTask) -> (project: Project, phase: Project.Phase)? {
        guard let project = project(task.place?.projectID), let phase = project.phase(of: task) else { return nil }
        return (project, phase)
    }

    /// The task of the same project that has to be finished before this one, if it is still there.
    func predecessor(of task: PlannerTask) -> PlannerTask? {
        guard let place = task.place, let before = self.task(place.after), before.place?.projectID == place.projectID else { return nil }
        return before
    }

    // MARK: Making and changing

    /// Adds a project, or replaces the one with the same identifier. The tasks of a phase that is gone
    /// move to the one before it.
    @discardableResult
    func saveProject(_ draft: Project) -> Project {
        let old = project(draft.id)
        let project = draft.tidied(from: old)
        if let old {
            var moved: [String: ProjectPlace?] = [:]
            for (id, var place) in places(in: project.id) where project.phase(place.phaseID) == nil {
                guard let home = project.phase(replacing: place.phaseID, of: old) else { continue }
                place.phaseID = home.id
                moved[id] = place
            }
            setPlaces(moved)
        }
        updateProjects { projects in
            if let index = projects.firstIndex(where: { $0.id == project.id }) { projects[index] = project } else { projects.append(project) }
        }
        return project
    }

    /// Puts a project away. Its tasks stay as they are, and it can be taken up again.
    func finishProject(_ id: UUID) {
        guard let project = project(id), project.finishedAt == nil else { return }
        setFinished(Date(), id)
        announce("“\(project.name)” is finished", symbol: "flag.checkered") { [weak self] in self?.setFinished(nil, id) }
    }

    func reopenProject(_ id: UUID) { setFinished(nil, id) }

    private func setFinished(_ date: Date?, _ id: UUID) {
        updateProjects { projects in
            guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
            projects[index].finishedAt = date
        }
    }

    /// Deletes a project but not its tasks: they stay in their folders. One Undo puts it all back.
    func deleteProject(_ id: UUID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let project = projects[index]
        let places = places(in: id)
        setPlaces(places.mapValues { _ in nil })
        updateProjects { $0.remove(at: index) }
        announce("Deleted “\(project.name)”\(places.isEmpty ? "" : " and kept its tasks")", symbol: "trash") { [weak self] in
            self?.updateProjects { $0.insert(project, at: min(index, $0.count)) }
            self?.setPlaces(places.mapValues { $0 })
        }
    }

    // MARK: Putting tasks in

    /// The phase being worked on: the first with something left to do, else the first still empty.
    func currentPhase(of project: Project) -> Project.Phase? {
        let phases = outline(of: project)
        return (phases.first { $0.done < $0.tasks.count } ?? phases.first(where: \.tasks.isEmpty) ?? phases.last)?.phase
    }

    /// The place a task gets in a phase, after those already there. What was set for it before (its start
    /// day, that it has begun) goes with it.
    func newPlace(in project: Project, phase: UUID, from old: ProjectPlace? = nil) -> ProjectPlace {
        let last = places(in: project.id).values.map(\.order).max() ?? -1
        var place = old ?? ProjectPlace(projectID: project.id, phaseID: phase)
        // The task it waited for was one of the other project's.
        if place.projectID != project.id { place.after = nil }
        (place.projectID, place.phaseID, place.order) = (project.id, phase, last + 1)
        return place
    }

    /// Moves a task to a phase, bringing it into the project if it isn't there yet.
    /// - Parameters:
    ///   - phase: nil for the phase being worked on. A task already in the project then stays where it is.
    ///   - announces: Says so, with Undo, for when the project is not on screen.
    func place(_ taskID: String, in projectID: UUID, phase phaseID: UUID? = nil, announces: Bool = false) {
        guard let task = task(taskID), let project = project(projectID) else { return }
        let current = task.place?.projectID == projectID ? project.phase(of: task) : nil
        guard let phase = project.phase(phaseID) ?? current ?? currentPhase(of: project), phase.id != current?.id else { return }
        let old = task.place
        setPlaces([taskID: newPlace(in: project, phase: phase.id, from: old)])
        guard announces else { return }
        announce("Moved “\(task.title)” to \(project.name) › \(phase.name)", symbol: Project.symbol) { [weak self] in
            self?.setPlaces([taskID: old])
        }
    }

    /// Gives a task other days, as when its bar is dragged along the roadmap.
    func setWorkDays(_ days: ClosedRange<Date>, of taskID: String) {
        guard var task = task(taskID), task.workDays != days else { return }
        task.setWorkDays(days)
        saveTask(task)
    }

    /// Takes a task out of its project. It stays in its folder.
    func removeFromProject(_ taskID: String) {
        guard let task = task(taskID), let (project, _) = placement(of: task) else { return }
        let old = task.place
        setPlaces([taskID: nil])
        announce("Took “\(task.title)” out of \(project.name)", symbol: Project.symbol) { [weak self] in
            self?.setPlaces([taskID: old])
        }
    }
}
